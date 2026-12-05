using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;

namespace PiDesktopWin;
public record Chat(Guid Id,string Folder,string Title);
public static class Program {
 [STAThread] public static void Main(){new Application().Run(new Desk());}
}
public sealed class Desk:Window {
 readonly string store=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"PiDesktop","sessions");
 ProcessStartInfo PiStart(string folder,bool interactive=false){
  var repo=Environment.GetEnvironmentVariable("PI_DESKTOP_PI_SOURCE");
  var bundled=Path.Combine(AppContext.BaseDirectory,"runtime","pi.exe");
  var si=new ProcessStartInfo(bundled){WorkingDirectory=folder,UseShellExecute=interactive};
  if(!string.IsNullOrWhiteSpace(repo)){
   var source=Path.Combine(Path.GetFullPath(repo),"packages","coding-agent","src");
   var resolver=Path.Combine(source,"experimental","source-resolver.ts");var cli=Path.Combine(source,"cli.ts");
   if(!File.Exists(resolver)||!File.Exists(cli))throw new IOException("PI_DESKTOP_PI_SOURCE 必须指向 Pi 源码根目录。");
   si.FileName="node.exe";si.ArgumentList.Add("--import");si.ArgumentList.Add(new Uri(resolver).AbsoluteUri);si.ArgumentList.Add(cli);
  }else if(!File.Exists(bundled))throw new IOException("未找到 Pi 运行时。源码开发请先设置 PI_DESKTOP_PI_SOURCE。");
  return si;
 }
 readonly string defaultDir=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),"pi");
 readonly List<Chat> chats=new(); readonly ListBox list=new(); readonly TextBox draft=new(){AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,MinHeight=62,MaxHeight=150,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
 readonly TextBlock welcome=new(){Text="冰雪之下，思路清晰。从哪里开始？",Foreground=Brush("#A8ADB5"),VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(32),IsHitTestVisible=false};
 readonly ChatTranscript log=new();
 readonly TextBlock status=new(){TextWrapping=TextWrapping.Wrap},folder=new(){TextTrimming=TextTrimming.CharacterEllipsis};readonly Button send=new(),choose=new();readonly ComboBox models=new(){MinWidth=155,MaxWidth=300,IsEditable=true,IsReadOnly=true},levels=new(){MinWidth=75};
 readonly Dictionary<string,TaskCompletionSource<JsonObject>> pending=new(); readonly SemaphoreSlim writer=new(1,1);Process? proc;Chat current;bool busy,opening,applying,closed;string index=>Path.Combine(store,"threads.json");
 static SolidColorBrush Brush(string hex)=>(SolidColorBrush)new BrushConverter().ConvertFromString(hex)!;
 static Button B(string title,RoutedEventHandler click){var b=new Button{Content=title,Padding=new Thickness(8,4,8,4),Margin=new Thickness(2)};b.Click+=click;return b;}
 static void Dock(Panel p,UIElement e,System.Windows.Controls.Dock pos){DockPanel.SetDock(e,pos);p.Children.Add(e);}
 Chat Blank()=>new(Guid.NewGuid(),defaultDir,"新对话"); bool Saved=>chats.Any(x=>x.Id==current.Id);
 readonly ScopeMenu scopeMenu; JsonObject? scopeReply; bool scopeAvailable,scopeWorking;Model? activeModel;
 public Desk(){scopeMenu=new ScopeMenu(models,ScopeRequest);current=Blank();Title="Pi 工作台 · Windows 预览版";Width=1080;Height=730;MinWidth=760;MinHeight=480;Background=Brush("#101720");Foreground=Brush("#D8E3EB");FontFamily=new FontFamily("Segoe UI, Microsoft YaHei UI");FontSize=14;
  var root=new DockPanel();Content=root;var side=new DockPanel{Width=200,Margin=new Thickness(10)};Dock(root,side,System.Windows.Controls.Dock.Left);Dock(side,B("＋ 新对话",(_,_)=>Switch(Blank())),System.Windows.Controls.Dock.Top);Dock(side,B("登录 Codex…",(_,_)=>Login()),System.Windows.Controls.Dock.Bottom);list.Background=Brush("#151F2A");list.Foreground=Foreground;list.DisplayMemberPath="Title";side.Children.Add(list);list.SelectionChanged+=(_,_)=>{if(list.SelectedItem is Chat c && c.Id!=current.Id)Switch(c);};
  var main=new DockPanel{Margin=new Thickness(12)};root.Children.Add(main);var bottom=new StackPanel();Dock(main,bottom,System.Windows.Controls.Dock.Bottom);bottom.Children.Add(folder);bottom.Children.Add(draft);var bar=new WrapPanel();bottom.Children.Add(bar);choose.Content="目录…";choose.Click+=(_,_)=>{var d=new OpenFolderDialog{Title="选择工作目录"};if(d.ShowDialog(this)==true){current=current with{Folder=d.FolderName};Update();}};bar.Children.Add(choose);bar.Children.Add(models);bar.Children.Add(levels);send.Click+=async(_,_)=>{if(busy)await Guard(()=>Rpc("abort"));else await Submit(false);};bar.Children.Add(send);bottom.Children.Add(status);var transcript=new Grid();transcript.Children.Add(log);transcript.Children.Add(welcome);main.Children.Add(transcript);draft.Background=Brush("#151F2A");draft.Foreground=Brush("#D8E3EB");draft.Padding=new Thickness(10);
  models.SelectionChanged+=async(_,_)=>{if(!applying && models.SelectedItem is Model m)await Guard(async()=>{await Rpc("set_model",new(){["provider"]=m.Provider,["modelId"]=m.Id});await Controls();});};levels.SelectionChanged+=async(_,_)=>{if(!applying && levels.SelectedItem is string l)await Guard(async()=>{await Rpc("set_thinking_level",new(){["level"]=l});await Controls();});};
  draft.PreviewKeyDown+=async(_,e)=>{var key=e.Key==Key.System?e.SystemKey:e.Key;if(key==Key.Enter && !Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)){e.Handled=true;await Submit(Keyboard.Modifiers.HasFlag(ModifierKeys.Alt));}};
  Loaded+=async(_,_)=>await Guard(async()=>{Directory.CreateDirectory(store);if(File.Exists(index))chats.AddRange(JsonSerializer.Deserialize<List<Chat>>(await File.ReadAllTextAsync(index))??new());Refresh();Update();status.Text="可直接输入；首次使用请先登录或配置 API Key。";draft.Focus();});Closing+=(_,_)=>{closed=true;Stop();};Update();}
 record Model(string Provider,string Id){public override string ToString()=>$"{Id}（{Provider}）";}
 void Refresh(){list.ItemsSource=null;list.ItemsSource=chats;list.SelectedItem=chats.Find(x=>x.Id==current.Id);}
 void Save(){File.WriteAllText(index+".tmp",JsonSerializer.Serialize(chats));File.Move(index+".tmp",index,true);}
 void UpdateWelcome()=>welcome.Visibility=!Saved && log.Empty?Visibility.Visible:Visibility.Collapsed;
 void Update(){UpdateWelcome();folder.Text="  "+current.Folder;choose.IsEnabled=!Saved && proc==null && !opening;send.Content=busy?"停止":"发送";send.IsEnabled=!opening;models.IsEnabled=levels.IsEnabled=proc!=null && !opening && !busy;}
 async Task Guard(Func<Task> action){try{await action();}catch(Exception ex){if(!closed)status.Text="提示："+ex.Message;}}
 void Login(){try{var si=PiStart(AppContext.BaseDirectory,true);foreach(var arg in new[]{"auth","login","openai-codex"})si.ArgumentList.Add(arg);Process.Start(si);status.Text="在登录窗口完成授权，再回到这里发送。";}catch(Exception ex){status.Text=ex.Message;}}
 async void Switch(Chat c){if(opening || busy){status.Text="请先等待或停止当前任务";Refresh();return;}if(draft.Text.Length>0 && MessageBox.Show(this,"切换会丢弃未发送草稿，继续？","Pi",MessageBoxButton.OKCancel)!=MessageBoxResult.OK){Refresh();return;}Stop();current=c;draft.Clear();log.Clear();status.Text="";applying=true;models.ItemsSource=null;levels.ItemsSource=null;applying=false;Refresh();Update();if(Saved)await Guard(Start);draft.Focus();}
 void Stop(){scopeMenu.Close();scopeAvailable=false;scopeReply=null;activeModel=null;var p=proc;proc=null;foreach(var cb in pending.Values)cb.TrySetCanceled();pending.Clear();if(p!=null){try{p.StandardInput.Close();if(!p.HasExited)p.Kill(true);}catch{}p.Dispose();}busy=false;}
 string PathForChat()=>Path.Combine(store,current.Id+".jsonl");
 async Task Start(){if(proc!=null)return;opening=true;Update();try{Directory.CreateDirectory(current.Folder);var si=PiStart(current.Folder);si.CreateNoWindow=true;si.RedirectStandardInput=si.RedirectStandardOutput=si.RedirectStandardError=true;si.StandardInputEncoding=new UTF8Encoding(false);si.StandardOutputEncoding=si.StandardErrorEncoding=Encoding.UTF8;foreach(var s in new[]{"--mode","rpc","-e",Path.Combine(AppContext.BaseDirectory,"scope-editor.ts"),"--tools","read,edit,write,powershell","--skill",Path.Combine(AppContext.BaseDirectory,"skills","latex","SKILL.md"),"--session",PathForChat()})si.ArgumentList.Add(s);if(!Saved){foreach(var s in new[]{"--model","openai-codex/gpt-6.2-sol","--thinking","xhigh"})si.ArgumentList.Add(s);}var p=new Process{StartInfo=si};p.Start();proc=p;_=Read(p);_=Errors(p);scopeAvailable=(await Rpc("get_commands"))["commands"]!.AsArray().Any(x=>S(x,"name")=="pi-desktop-scope");await Controls();var r=await Rpc("get_messages");log.Restore(r["messages"]?.AsArray()??new(),current.Folder);status.Text="就绪";}catch{Stop();throw;}finally{opening=false;Update();}}
 async Task Errors(Process p){try{while(await p.StandardError.ReadLineAsync() is string l)if(proc==p && !busy)status.Text=l;}catch(ObjectDisposedException){}catch(IOException){}catch(InvalidOperationException){}}
 async Task Read(Process p){try{var since=Stopwatch.StartNew();while(await p.StandardOutput.ReadLineAsync() is string l){if(proc!=p)return;if(JsonNode.Parse(l) is JsonObject e)Event(e);if(since.ElapsedMilliseconds>=8){await System.Windows.Threading.Dispatcher.Yield(System.Windows.Threading.DispatcherPriority.Background);since.Restart();}}}catch(Exception ex){if(proc==p)status.Text=ex.Message;}finally{if(proc==p){Stop();Update();status.Text="Pi 已断开；可再次发送以重连。";}}}
 async Task Write(JsonObject cmd){var p=proc??throw new IOException("Pi 未连接");await writer.WaitAsync();try{if(proc!=p)throw new IOException("会话已切换");await p.StandardInput.WriteLineAsync(cmd.ToJsonString());await p.StandardInput.FlushAsync();}finally{writer.Release();}}
 async Task<JsonObject> Rpc(string type,JsonObject? args=null){args??=new();var id=Guid.NewGuid().ToString();args["type"]=type;args["id"]=id;var t=new TaskCompletionSource<JsonObject>(TaskCreationOptions.RunContinuationsAsynchronously);pending[id]=t;try{await Write(args);return await t.Task.WaitAsync(TimeSpan.FromSeconds(45));}finally{pending.Remove(id);}}
 void ModelOptions(JsonArray a){var was=applying;applying=true;try{var opts=a.Select(x=>new Model(S(x,"provider"),S(x,"id"))).ToList();models.ItemsSource=opts;models.SelectedItem=opts.FirstOrDefault(x=>x==activeModel);if(models.SelectedItem==null)models.Text=activeModel?.ToString()??"";}finally{applying=was;}}
 async Task<JsonObject> ScopeRequest(JsonObject q){if(!scopeAvailable)throw new IOException("Pi 未加载范围编辑扩展");if(scopeWorking||busy)throw new IOException("请等待当前操作结束");scopeWorking=true;scopeReply=null;try{var result=await Rpc("prompt",new(){["message"]="/pi-desktop-scope "+Convert.ToBase64String(Encoding.UTF8.GetBytes(q.ToJsonString()))});if(S(result,"disposition")!="handled" || scopeReply?["ok"]?.GetValue<bool>()!=true)throw new IOException(scopeReply?["error"]?.ToString()??"Pi 未确认范围操作");var effective=scopeReply["scope"]!.AsArray();ModelOptions(effective.Count>0?effective:scopeReply["models"]!.AsArray());return scopeReply;}finally{scopeWorking=false;}}
 async Task Controls(){applying=true;try{var state=await Rpc("get_state");activeModel=new Model(S(state["model"],"provider"),S(state["model"],"id"));if(scopeAvailable)await ScopeRequest(new(){["op"]="get"});else ModelOptions((await Rpc("get_available_models"))["models"]!.AsArray());var l=await Rpc("get_available_thinking_levels");levels.ItemsSource=l["levels"]?.AsArray().Select(x=>x!.ToString()).ToList();levels.SelectedItem=S(state,"thinkingLevel");}finally{applying=false;}}
 static string S(JsonNode? o,string key)=>o?[key]?.ToString()??"";
 static string TextOf(JsonNode? m)=>m?["content"] is JsonArray a?string.Join("\n",a.Where(x=>S(x,"type")=="text").Select(x=>S(x,"text"))):S(m,"content");
 void History(JsonObject m)=>log.History(m,current.Folder);
 async Task Submit(bool follow){var text=draft.Text.Trim();if(opening||text.Length==0)return;if(text=="/new"){draft.Clear();Switch(Blank());return;}await Guard(async()=>{await Start();var words=text.Split(' ',2,StringSplitOptions.TrimEntries);if(words[0]=="/scoped-models"){var state=await ScopeRequest(new(){["op"]="get"});draft.Clear();scopeMenu.Open(state,words.Length>1?words[1]:"",activeModel?.Provider+"/"+activeModel?.Id);return;}if(text=="/model"||text=="/thinking"){draft.Clear();(text=="/model"?models:levels).IsDropDownOpen=true;return;}if(text.StartsWith('/') && !text.StartsWith("/skill:")){status.Text="预览版支持 /new、/model、/thinking、/scoped-models 和已安装的 /skill:name。";return;}draft.Clear();try{await Rpc("prompt",new(){["message"]=text,["streamingBehavior"]=follow?"followUp":"steer"});}catch{draft.Text=text+(draft.Text.Length>0?"\n"+draft.Text:"");throw;}});}
 void Event(JsonObject e){var m=e["message"] as JsonObject;switch(S(e,"type")){
  case "response":if(pending.TryGetValue(S(e,"id"),out var t)){if(e["success"]?.GetValue<bool>()==true)t.TrySetResult(e["data"] as JsonObject??new());else t.TrySetException(new IOException(S(e,"error")));}break;
  case "agent_start":busy=true;Update();status.Text="生成中…";break;case "agent_settled":busy=false;Update();status.Text="就绪";break;
  case "message_start":if(m!=null && S(m,"role")=="user"){var txt=ChatMarkup.UserText(TextOf(m));if(!Saved){current=current with{Title=txt.Length==0?"对话":txt[..Math.Min(32,txt.Length)]};chats.Insert(0,current);Save();Refresh();}History(m);}else if(m!=null && S(m,"role")=="assistant"){log.StartReply();}break;
  case "message_update":var a=e["assistantMessageEvent"];if(S(a,"type")=="text_delta"){log.Delta(S(a,"delta"));}break;
  case "message_end":if(m!=null && S(m,"role")=="assistant"){log.Finish(m,current.Folder);}else if(m!=null && S(m,"role")=="toolResult")History(m);break;
  case "tool_execution_start":status.Text="正在运行 "+S(e,"toolName");break;
  case "extension_ui_request":var method=S(e,"method");if(method=="setStatus" && S(e,"statusKey")=="pi-desktop:scope-editor"){scopeReply=JsonNode.Parse(S(e,"statusText"))?.AsObject();}else if(method=="notify")status.Text=S(e,"message");else if(method is "select" or "confirm" or "input" or "editor"){_=Guard(()=>Write(new JsonObject{["type"]="extension_ui_response",["id"]=S(e,"id"),["cancelled"]=true}));status.Text="预览版未支持该扩展交互，已取消。";}break;
 }}
}
