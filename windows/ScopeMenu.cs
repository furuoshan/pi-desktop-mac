using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;

namespace PiDesktopWin;
// A model-combo-style popup. Its checkmarks come from the backend, not tentative UI state.
internal sealed class ScopeMenu {
    record Row(string Id,string Name,bool On){public override string ToString()=>(On?"✓  ":"　  ")+Name;}
    readonly Popup popup=new(){Placement=PlacementMode.Top,StaysOpen=false,AllowsTransparency=true};
    readonly ListBox list=new(){MaxHeight=255,MinHeight=30};readonly TextBox search=new();readonly TextBlock hint=new(){TextWrapping=TextWrapping.Wrap};readonly StackPanel box=new(){Background=Brushes.White,Width=330,Margin=new Thickness(1)};
    readonly Func<JsonObject,Task<JsonObject>> request;List<Row> rows=new();bool waiting;
    public ScopeMenu(UIElement anchor,Func<JsonObject,Task<JsonObject>> request){this.request=request;popup.PlacementTarget=anchor;popup.Child=new Border{Background=Brushes.SlateGray,Child=box};box.Children.Add(new TextBlock{Text="编辑模型范围",FontWeight=FontWeights.Bold});search.ToolTip="筛选模型或提供商";box.Children.Add(search);box.Children.Add(list);box.Children.Add(hint);
        var bar=new WrapPanel();foreach(var (name,op) in new[]{("全选","all"),("清空","clear"),("提供商","provider"),("保存设置","save")}){var b=new Button{Content=name,Margin=new Thickness(2),Padding=new Thickness(5,2,5,2)};b.Click+=async(_,_)=>await Act(op);bar.Children.Add(b);}box.Children.Add(bar);search.TextChanged+=(_,_)=>Filter(null);list.PreviewMouseLeftButtonUp+=async(_,e)=>{if(e.OriginalSource is DependencyObject obj && ItemsControl.ContainerFromElement(list,obj) is ListBoxItem item && item.Content is Row r){list.SelectedItem=r;e.Handled=true;await Act("toggle");}};
        box.PreviewKeyDown+=async(_,e)=>{var k=e.Key==Key.System?e.SystemKey:e.Key;var mods=Keyboard.Modifiers;string? op=mods switch{ModifierKeys.Control=>k switch{Key.S=>"save",Key.A=>"all",Key.X=>"clear",Key.P=>"provider",_=>null},ModifierKeys.Alt=>k switch{Key.Up=>"up",Key.Down=>"down",_=>null},ModifierKeys.None when k==Key.Enter=>"toggle",_=>null};if(op!=null){e.Handled=true;if(!e.IsRepeat)await Act(op);return;}if(k==Key.Escape){e.Handled=true;Close();}else if(mods==ModifierKeys.None && (k==Key.Up||k==Key.Down) && list.Items.Count>0){e.Handled=true;list.SelectedIndex=Math.Clamp(list.SelectedIndex+(k==Key.Down?1:-1),0,list.Items.Count-1);list.ScrollIntoView(list.SelectedItem);}};
    }
    public void Close()=>popup.IsOpen=false;
    public void Open(JsonObject state,string filter,string current){search.Text=filter;Apply(state,current);popup.IsOpen=true;search.Focus();}
    void Filter(string? id){var visible=rows.Where(r=>r.Id.Contains(search.Text,StringComparison.OrdinalIgnoreCase)||r.Name.Contains(search.Text,StringComparison.OrdinalIgnoreCase)).ToList();list.ItemsSource=visible;list.SelectedItem=visible.FirstOrDefault(x=>x.Id==id)??visible.FirstOrDefault();if(list.SelectedItem!=null)list.ScrollIntoView(list.SelectedItem);}
    void Apply(JsonObject r,string? keep){var enabled=r["enabled"]!.AsArray().Select(x=>x!.ToString()).ToList();var models=r["models"]!.AsArray().OfType<JsonObject>().ToDictionary(x=>x["provider"]+"/"+x["id"],x=>(x["name"]??x["id"]) + "（"+x["provider"]+"）");var set=enabled.ToHashSet();rows=enabled.Concat(models.Keys.Where(x=>!set.Contains(x))).Select(x=>new Row(x,models.GetValueOrDefault(x,x+"（不可用）"),set.Contains(x))).ToList();Filter(keep);hint.Text=(r["saved"]?.GetValue<bool>()==true?"已保存":"当前会话")+$" · 已选 {enabled.Count}/{models.Count} · Esc 关闭";}
    async Task Act(string op){if(waiting)return;var id=(list.SelectedItem as Row)?.Id;if(id==null && op is "toggle" or "provider" or "up" or "down")return;waiting=true;try{var q=new JsonObject{["op"]=op,["id"]=id};if(op is "all" or "clear")q["targets"]=new JsonArray(list.Items.OfType<Row>().Select(r=>(JsonNode?)JsonValue.Create(r.Id)).ToArray());Apply(await request(q),id);}catch(Exception e){hint.Text=e.Message;}finally{waiting=false;}}
}
