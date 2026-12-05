using System.IO;
using System.Text;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using WpfMath.Parsers;
using WpfMath.Rendering;
using XamlMath;

namespace PiDesktopWin;
internal sealed class ChatTranscript:Grid {
    readonly RichTextBox view=new(){IsReadOnly=true,IsDocumentEnabled=true,IsUndoEnabled=false,BorderThickness=new Thickness(0),Padding=new Thickness(10),VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,Background=Ink("#151F2A"),Foreground=Ink("#A8ADB5"),FontSize=15};
    readonly Button jump=new(){Content="↓",ToolTip="返回底部",Width=30,Height=30,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Bottom,Margin=new Thickness(0,0,0,6),Visibility=Visibility.Collapsed};
    readonly DispatcherTimer paint=new(){Interval=TimeSpan.FromMilliseconds(33)};readonly StringBuilder pending=new();Paragraph? active;bool first,follow=true,scheduled;int epoch;
    public bool Empty {get;private set;}=true;
    static SolidColorBrush Ink(string hex){var b=(SolidColorBrush)new BrushConverter().ConvertFromString(hex)!;b.Freeze();return b;}
    static readonly Brush accent=Ink("#EEF5FA"),label=Ink("#9AB7C8");
    public ChatTranscript(){Children.Add(view);Children.Add(jump);jump.Click+=(_,_)=>{follow=true;view.ScrollToEnd();};paint.Tick+=(_,_)=>Flush();view.AddHandler(ScrollViewer.ScrollChangedEvent,new ScrollChangedEventHandler((_,e)=>{if(e.OriginalSource is not ScrollViewer)return;var away=e.ExtentHeight-e.ViewportHeight-e.VerticalOffset>2;if(e.ExtentHeightChange==0 && e.ViewportHeightChange==0 && e.VerticalChange!=0)follow=!away;jump.Visibility=away?Visibility.Visible:Visibility.Collapsed;if(follow && away && e.ExtentHeightChange!=0)Pin();}));}
    void Pin(){if(!follow || scheduled)return;scheduled=true;var stamp=epoch;Dispatcher.BeginInvoke(DispatcherPriority.Loaded,new Action(()=>{if(stamp!=epoch)return;scheduled=false;if(follow)view.ScrollToEnd();}));}
    public void Clear(){epoch++;paint.Stop();pending.Clear();active=null;first=true;follow=true;scheduled=false;Empty=true;view.BeginAnimation(OpacityProperty,null);view.Opacity=1;view.Document=new FlowDocument(){PagePadding=new Thickness(4)};jump.Visibility=Visibility.Collapsed;}
    public void Restore(JsonArray messages,string cwd){Clear();view.Opacity=0;foreach(var m in messages.OfType<JsonObject>())History(m,cwd);int stamp=epoch;Dispatcher.BeginInvoke(DispatcherPriority.Loaded,new Action(()=>{if(stamp!=epoch)return;view.UpdateLayout();view.ScrollToEnd();view.UpdateLayout();view.Opacity=1;if(SystemParameters.ClientAreaAnimation && !Empty)view.BeginAnimation(OpacityProperty,new DoubleAnimation(0,1,TimeSpan.FromMilliseconds(480)){FillBehavior=FillBehavior.Stop});}));}
    static Paragraph NewRow(string name){var p=new Paragraph{Margin=new Thickness(1,5,6,10)};p.Inlines.Add(new Run(name+"："){Foreground=label});return p;}
    public void StartReply(){Flush();active=null;first=true;}
    public void Delta(string s){if(s.Length==0)return;pending.Append(s);if(first){first=false;Flush();}else if(!paint.IsEnabled)paint.Start();}
    void Flush(){paint.Stop();if(pending.Length==0)return;if(active==null){active=NewRow("Pi");view.Document.Blocks.Add(active);}active.Inlines.Add(new Run(pending.ToString()));pending.Clear();Empty=false;Pin();}
    public void Finish(JsonObject m,string cwd){paint.Stop();pending.Clear();if(active!=null){view.Document.Blocks.Remove(active);active=null;}History(m,cwd);}
    static string Text(JsonObject m)=>m["content"] is JsonArray a?string.Join("\n",a.OfType<JsonObject>().Where(n=>(string?)n["type"]=="text").Select(n=>(string?)n["text"])):(string?)m["content"]??"";
    public void History(JsonObject m,string cwd){string role=(string?)m["role"]??"",text=Text(m);if(role=="assistant" && (string?)m["errorMessage"] is {Length:>0} err)text+="\n"+err;if(role=="user")text=ChatMarkup.UserText(text);if(role is not ("user" or "assistant" or "toolResult" or "custom"))return;
        if(text.Length==0 && !(m["content"] is JsonArray arr && arr.OfType<JsonObject>().Any(n=>(string?)n["type"]=="image")))return;
        if(role=="toolResult" || role=="custom"){var box=new Expander{Header=new TextBlock{Text=((string?)m["toolName"]??"工具")+" · "+text.Split('\n',2)[0],TextTrimming=TextTrimming.CharacterEllipsis,TextWrapping=TextWrapping.NoWrap,Foreground=label},IsExpanded=false,Foreground=accent};box.Expanded+=(_,_)=>{if(box.Content==null)box.Content=new TextBox{Text=text,TextWrapping=TextWrapping.Wrap,IsReadOnly=true,Foreground=accent,Background=Brushes.Transparent,BorderThickness=new Thickness(0)};};view.Document.Blocks.Add(new BlockUIContainer(box));}
        else{var row=NewRow(role=="user"?"你":"Pi");int localImages=0;foreach(var part in ChatMarkup.Parse(text)){
            if(part.Kind is PartKind.InlineMath or PartKind.DisplayMath && Formula(part) is Image f){if(part.Kind==PartKind.DisplayMath)row.Inlines.Add(new LineBreak());row.Inlines.Add(new InlineUIContainer(f){BaselineAlignment=BaselineAlignment.Center});if(part.Kind==PartKind.DisplayMath)row.Inlines.Add(new LineBreak());}
            else if(part.Kind==PartKind.Strong)row.Inlines.Add(new Bold(new Run(part.Value)){Foreground=accent});else if(part.Kind==PartKind.LocalImage && localImages<6 && LocalPicture(part.Value,cwd) is Image img){row.Inlines.Add(new InlineUIContainer(img));localImages++;}else row.Inlines.Add(new Run(part.Raw));}
            if(m["content"] is JsonArray blocks)foreach(var b in blocks.OfType<JsonObject>().Where(b=>(string?)b["type"]=="image").Take(6)){if((string?)b["data"] is {Length:>0 and <=28000000} data){try{using var mem=new MemoryStream(Convert.FromBase64String(data));row.Inlines.Add(new InlineUIContainer(Picture(mem)));}catch(Exception){row.Inlines.Add(new Run("[无法预览图片]"));}}}
            view.Document.Blocks.Add(row);}
        Empty=false;Pin();}
    static readonly Dictionary<(string,bool),DrawingImage> cache=new();
    static Image? Formula(Piece part){var tex=part.Value.Trim();bool block=part.Kind==PartKind.DisplayMath;if(tex.Length is 0 or >4096)return null;int depth=0;foreach(char c in tex){if(c=='{' && ++depth>64)return null;if(c=='}')depth--;}
        try{if(!cache.TryGetValue((tex,block),out var src)){int size=block?19:15;var formula=WpfTeXFormulaParser.Instance.Parse(tex);var env=WpfTeXEnvironment.Create(block?TexStyle.Display:TexStyle.Text,size,"Segoe UI",accent);var geometry=formula.RenderToGeometry(env,scale:size);if(geometry.Bounds.IsEmpty)return null;src=new DrawingImage(new GeometryDrawing(accent,null,geometry));src.Freeze();if(cache.Count>=128)cache.Remove(cache.Keys.First());cache[(tex,block)]=src;}return new Image{Source=src,Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly,MaxWidth=620,ToolTip=tex};}catch(Exception){return null;}}
    static Image Picture(Stream s){var b=new BitmapImage();b.BeginInit();b.CacheOption=BitmapCacheOption.OnLoad;b.DecodePixelWidth=900;b.StreamSource=s;b.EndInit();b.Freeze();return new Image{Source=b,MaxWidth=420,MaxHeight=280,Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly};}
    static Image? LocalPicture(string raw,string cwd){try{var relative=Uri.UnescapeDataString(raw);if(relative.Contains(':') || Path.IsPathRooted(relative))return null;var root=Path.GetFullPath(cwd);if(root.StartsWith(@"\\"))return null;var path=Path.GetFullPath(Path.Combine(root,relative));var rel=Path.GetRelativePath(root,path);if(rel==".." || rel.StartsWith(".."+Path.DirectorySeparatorChar) || Path.IsPathRooted(rel) || !new[]{".png",".jpg",".jpeg",".gif",".webp"}.Contains(Path.GetExtension(path).ToLowerInvariant()))return null;for(var f=path;f!=null;f=Path.GetDirectoryName(f))if(File.GetAttributes(f).HasFlag(FileAttributes.ReparsePoint))return null;using var fs=File.OpenRead(path);return fs.Length<=20*1024*1024?Picture(fs):null;}catch(Exception){return null;}}
}
