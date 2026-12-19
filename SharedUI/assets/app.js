(() => {
"use strict";
const $ = id => document.getElementById(id);
const catalog = @@CATALOG@@;
const ids = Object.keys(catalog).sort((a,b) => {
  const pa=catalog[a].positions, pb=catalog[b].positions;
  const pos = p => p["Travel and places"] ?? (5000+Math.min(...Object.values(p)));
  return pos(pa)-pos(pb);
});
const show = (id,yes=true) => { $(id).hidden=!yes; };
const say = (id,value) => { $(id).textContent=value||""; };
const on = (id,fn) => { $(id).addEventListener("click",fn); };
const mac=window.webkit?.messageHandlers?.emote;
function post(Action,extra={}){
  const message={Action,Token:"@@TOKEN@@",...extra};
  if(mac)mac.postMessage(message);
  else window.chrome.webview.postMessage(JSON.stringify(message));
}
if(mac){
  say("platform","macOS");
  say("welcomeAction","Connect the Teams cache");
  say("welcomeHint","Click Connect Cache in the Mac folder picker. If Teams is open, choose Restart Teams when you’re ready.");
  document.querySelector(".hero .eyebrow").textContent="EmoteSwap for Mac";
  $("code").closest("label").hidden=true;
  document.querySelector("#welcome details .instruction p strong").nextSibling.textContent=" in Finder. View access is enough for the approved folder.";
  document.querySelector("#welcome .stack p").textContent="Choose the approved folder and compare the publisher code with the one you received separately.";

  document.querySelector("#scanPanel .instruction p strong").nextSibling.textContent=" in a draft and clear it. Quit Teams with ⌘Q before applying changes.";
  document.querySelectorAll("#scanPanel .instruction p")[1].textContent="Choose the Teams cache once. Use Copy cache path, then ⇧⌘G and ⌘V in the folder chooser.";
  document.querySelector("#setup .panel:last-child p").textContent="Quit Teams to restore saved originals and pause automatic installs.";
  say("motionLabel","Installed animated slots");
  for(const key of ["path","choose","tools","manage"])show(key);
  for(const key of ["path","tools","manage"])on(key,()=>post(key));
  on("choose",()=>act("choose",{},"Choose the Teams cache…"));
}
let queueKey="";
function review(v){
  const owner=!!v.Owner;
  show("reviewNav",owner);
  if(!owner&&page==="review")go("library");
  say("pending",v.Pending?String(v.Pending):"");
  say("access",owner?"Publisher":"Can view");
  say("editLabel",owner?"Publish":"Suggest");
  say("addLabel",owner?"＋ Publish":"＋ Suggest");
  say("submit",owner?"Publish change":"Submit for review");
  document.querySelector("#suggest h1").textContent=owner?"Publish a change":"Suggest a change";
  document.querySelector("#suggest .content p").textContent=owner?"Changes apply to the shared library, including earlier messages and reactions.":"The publisher reviews requests. Anyone with edit access to the inbox can see pending suggestions.";
  document.querySelector("#needInbox h2").textContent=owner?"Publishing unavailable":"Connect the suggestions folder";
  if(owner&&!v.Ready)say("inboxWhy","Check the approved folder and your write access.");
  const key=JSON.stringify([v.Revision,v.Pending,v.Offset,v.Loading,v.Reviews,v.InboxNote,v.Ready]);
  if(key===queueKey)return;
  queueKey=key;$("queue").replaceChildren();
  if(!owner)return;
  const rows=v.Reviews||[];
  say("reviewCount",v.Loading?"Loading suggestions…":v.Pending?
    (v.Offset+1)+"–"+(v.Offset+rows.length)+" of "+v.Pending+" pending":v.InboxNote||"No pending suggestions.");
  $("prev").disabled=v.Loading||!v.Offset;$("next").disabled=v.Loading||v.Offset+5>=v.Pending;
  for(const r of rows){
    const card=document.createElement("article");card.className="panel";
    function add(tag,text,cls=""){const el=document.createElement(tag);el.className=cls;el.textContent=text;card.append(el);return el}
    add("h2",r.Title);add("p",r.Detail);
    if(r.Image){const image=add("img","","art");image.alt="Proposed artwork";image.src=r.Image}
    if(r.Warning)add("p",r.Warning,"callout");
    if(r.Valid){
      const actions=add("div","","actions");
      for(const [action,title,cls] of [["approve","Approve","primary"],["redirect","Choose free slot",""],["decline","Decline","warn"]]){
        if(action==="redirect"&&!r.Art)continue;
        const button=document.createElement("button");button.textContent=title;button.className=cls;
        button.disabled=!v.Ready||(action==="approve"&&!!r.Warning);
        button.onclick=()=>act(action,{ID:r.ID},"Reviewing suggestion…");actions.append(button);
      }
    }
    $("queue").append(card)
  }
}
on("prev",()=>post("reviews",{Offset:state.Offset-5}));
on("next",()=>post("reviews",{Offset:state.Offset+5}));
on("reloadQueue",()=>act("refresh"));
let page="library",state=null,working=false,draft=false,scanOK=false,filterRev="",formRev="";
let pictures={},tiles={},observer,previousRequest,timer,waitForPicture=0,confirmed=null;
const lowMotion=window.matchMedia("(prefers-reduced-motion: reduce)");
function toast(text,bad=false) {
  say("toast",text);$("toast").className=bad?"error":"";
  show("toast");clearTimeout(timer);timer=setTimeout(()=>show("toast",false),bad?7300:4000);
}
function progress(text) {
  working=!!text;show("progress",working);say("progress",text);
  document.querySelectorAll("main section").forEach(section=>section.inert=working);
  $("refresh").disabled=working;
}
function act(action,extra={},message="Checking the shared folders…"){
  if(working)return;
  previousRequest=action;failed=false;progress(message);post(action,{Release:state?.Revision||"",...extra});
}
function ask(title,text,okLabel,yes){
  say("confirmTitle",title);say("confirmText",text);say("yes",okLabel);
  confirmed=yes;$("confirm").showModal();$("cancel").focus();
}
on("cancel",()=>$("confirm").close());
on("yes",()=>{$("confirm").close();if(confirmed)confirmed();confirmed=null;});
function go(p){
  if(p==="review"&&page!==p)post("reviews",{Offset:0});
  page=p;
  const connected=!!state?.Approved;
  const section=!connected&&p!=="setup"?"welcome":p;
  if(!connected&&p==="setup")$("scanPanel").open=true;
  document.querySelectorAll("main section").forEach(s=>s.hidden=s.id!==section);
  document.querySelectorAll("[data-page]").forEach(b=>{
    b.setAttribute("aria-current",String(b.dataset.page===p));
    b.disabled=!connected&&b.dataset.page==="suggest";
  });
  if(p==="library"&&connected)paintGrid();
  if(p==="suggest"&&state?.Ready&&formRev!==state.Revision)resetForm();
  document.querySelector("main").scrollTop=0;
}
document.querySelectorAll("[data-page],[data-go]").forEach(b=>b.onclick=()=>go(b.dataset.page||b.dataset.go));
function item(k){return state.Items.find(r=>r.Slot===k)}
function label(k){
  const slot=catalog[k],alias=item(k)?.Alias;
  return slot.character+"  "+slot.title+(alias?"   ·   "+alias:"");
}
function paintGrid(){
  const text=$("query").value.toLowerCase().trim();
  const query=state.Revision+"|"+text;
  if(query===filterRev)return;filterRev=query;
  const match=state.Items.filter(p=>{
    const k=p.Slot;return (p.Alias+" "+catalog[k].title+" "+catalog[k].character+" "+k).toLowerCase().includes(text)
  });
  say("count",text?match.length+" of "+state.Items.length+" approved emoji":state.Items.length+" approved emoji");
  show("none",match.length===0);$("grid").replaceChildren();tiles={};
  if(observer)observer.disconnect();
  observer=new IntersectionObserver(entries=>{
    const wanted=[];
    entries.forEach(({target,isIntersecting})=>{
      if(!isIntersecting)return;
      observer.unobserve(target);
      if(!pictures[target.dataset.slot])wanted.push(target.dataset.slot);
    });
    for(let i=0;i<wanted.length;i+=24)post("images",{Release:state.Revision,Slots:wanted.slice(i,i+24)});
  },{root:document.querySelector("main"),rootMargin:"150px"});
  for(const p of match){
    const k=p.Slot,slot=catalog[k];
    const b=document.createElement("button");
    b.type="button";b.className="emoji";b.title=p.Alias+" · Copy "+slot.title;b.dataset.slot=k;
    b.setAttribute("aria-label",b.title);
    const native=document.createElement("span");native.className="native";native.textContent=slot.character;
    const im=document.createElement("img");im.alt="";if(pictures[k])im.src=pictures[k];im.draggable=false;
    const name=document.createElement("span");name.className="name";name.textContent=p.Alias;
    b.append(native,im,name);
    if(p.Moving){
      const marker=document.createElement("span");marker.className="motion";marker.setAttribute("aria-hidden","true");b.append(marker);
      let delay;
      const begin=()=>{if(lowMotion.matches)return;clearTimeout(delay);delay=setTimeout(()=>{if(b.isConnected){b.dataset.play="yes";post("images",{Release:state.Revision,Slots:[k],Animate:true})}},180)};
      const end=()=>{clearTimeout(delay);delete b.dataset.play;if(pictures[k])im.src=pictures[k]};
      b.onmouseenter=begin;b.onmouseleave=end;b.onfocus=begin;b.onblur=end;
    }
    b.onclick=()=>post("copy",{Slot:k});
    $("grid").append(b);tiles[k]={b,im};observer.observe(b);
  }
}
$("query").oninput=paintGrid;
function displayReport(r){
  show("results",!!r);show("copyMissing",!!r?.Missing?.length);
  if(!r)return;
  say("layout",r.Layout);say("slots",r.Matched+" / "+r.Available);
  say("local",r.Current);say("motion",r.Motion);
  say("detail",r.Incomplete+" emoji with missing sizes · "+r.Skipped+" skipped · "+r.Locked+" locked"+(r.Current?" · "+r.Compact+" compact · "+r.Still+" animation fallbacks":""));
  show("limit",r.Layout==="Block files"||r.Matched===0);
  say("limit",r.Matched===0&&r.Layout!=="Block files"?"Apply can prepare unseen emoji in a supported cache. On a fresh profile, try one standard smiley in a draft first.":
    "This cache has fixed image sizes. Expect still images for most animations, reduced colors and only the sizes Teams has already loaded.");
  $("coverage").replaceChildren();
  for(const p of (state.Approved?state.Items:ids.filter(k=>Object.hasOwn(r.Coverage,k)).map(k=>({Slot:k,Alias:catalog[k].title})))){
    const row=document.createElement("div");row.className="between";
    const title=document.createElement("span"),status=document.createElement("small");
    title.textContent=catalog[p.Slot].character+"  "+p.Alias;
    status.textContent=r.Coverage[p.Slot]?r.Coverage[p.Slot]+" px":"Missing";
    if(r.Remaining?.[p.Slot])status.textContent+=" · "+r.Remaining[p.Slot]+" pending";
    row.append(title,status);$("coverage").append(row);
  }
}
let skipAuto=false,justConnected=false;
function guide(v){
  show("guide",!!v.Approved);
  if(!v.Approved)return;
  function step(n,title,detail,label,target,skip=false){
    say("guideStep",n===4?"Setup complete":n===3?"Finishing setup":"Next step");
    document.querySelectorAll("#track i").forEach((el,i)=>el.classList.toggle("active",i<n));
    say("guideTitle",title);say("guideDetail",detail);
    show("guideNext",!!target);say("guideNext",label);show("guideSkip",skip);
    $("guideNext").onclick=()=>{
      if(target==="restartTeams"){
        ask("Restart Teams now?","Finish calls and save any work first. EmoteSwap will quit Teams normally, update the images and reopen Teams.","Restart Teams",()=>act("restartTeams",{},"Requesting a normal quit…"));
      }else if(target==="library"||target==="folders")go(target);
      else if(target&& !$(target).disabled)$(target).click();
    };
  }
  if(v.Restarting)return step(3,"Restarting Teams","EmoteSwap will reopen Teams after updating the images.");
  if(v.Busy)return step(3,"Checking your emoji",v.Status||"Please wait while EmoteSwap checks your images.");
  if(v.GitHub&&v.Refreshing&&!v.Signed)return step(1,"Checking GitHub","Verifying the latest library. Your existing emoji stay in place.");
  if(v.GitHub&&!v.Signed)return step(1,"GitHub sync paused","Check your connection and refresh to retry.","Retry","refresh");
  if(!v.Signed)return step(1,"Check your library","Let OneDrive finish syncing, then verify the approved folder.","Check folders","folders");
  if(mac&&!v.Connected)return step(1,"Connect Teams","Click Connect Cache in the folder picker. If it opens elsewhere, use Copy path in the picker, then ⇧⌘G, ⌘V and Return.","Connect Cache","choose");
  const r=v.Result;
  if(v.GitHub&&v.InstallIssue)
    return step(2,"Check Teams setup",v.InstallIssue,"Check again",mac||v.Stopped?"scan":"refresh");
  if(v.GitHub&&!mac&&v.PreviouslyVerified&&!v.PendingInstall&&!v.Stopped&&!r)
    return step(4,"Last install verified","This version of the library passed its last check. "+(v.Auto?"EmoteSwap will check again when you quit Teams.":"Automatic installs are off."),"View library","library");
  if(v.GitHub&&v.Auto&&v.PendingInstall&&v.Stopped)
    return step(3,"Installing emoji","Keep Teams closed. EmoteSwap checks the images and saves your originals automatically.");
  if(r && !r.Available && !r.Current && !v.PendingInstall && !r.Skipped && !r.Locked)
    return step(4,"Library is empty","There are no approved emoji right now. Leave EmoteSwap running to receive additions.","View library","library");
  if(r?.Current>0 && !r.Incomplete && !v.Problem && !r.Skipped && !r.Locked && r.Matched===r.Available && !v.PendingInstall && (mac||v.CanAuto)){
    if(!v.Auto&&!skipAuto&&v.CanAuto)return step(3,"Keep emoji up to date","Leave EmoteSwap running. Approved library changes install when Teams closes.","Enable automatic updates","auto",true);
    return step(4,"Your emoji are installed",v.GitHub?((v.Stopped?"Open Teams. ":"")+"Choose Emoji → Travel and places in a chat. "+(v.Auto?"Leave EmoteSwap running for updates.":"Automatic installs are off.")):"Reopen Teams after installation. Try Travel and places in a chat. To submit suggestions, connect the optional inbox under Shared folders.","View library","library");
  }
  if(v.GitHub&&mac&&v.Auto&&!v.Stopped)
    return step(2,"Restart Teams","Finish any calls first. EmoteSwap will close Teams, update your emoji and reopen it. You can also quit Teams yourself with ⌘Q.","Restart Teams","restartTeams");
  if(v.GitHub&&!mac&&v.Auto&&v.PendingInstall&&!v.Stopped)
    return step(2,"Quit Teams","Right-click Teams in the system tray and choose Quit. Keep EmoteSwap open. Wait for Setup complete before reopening Teams.");
  if(r?.Current>0 && r.Incomplete && !v.Stopped && v.Auto)
    return step(2,"Some images still need updating","Quit Teams completely and leave EmoteSwap running. Check the image counts below before reopening Teams.","Check again","refresh");
  if(!v.Stopped)return step(2,"Quit Teams",mac?"Press ⌘Q in Teams, then return here.":"Right-click Teams in the system tray and choose Quit.","Check again","refresh");
  if(v.GitHub&&v.Auto&&r&&r.Incomplete&&!v.PendingInstall&&v.Stopped&&!scanOK)
    return step(2,r.Current?"Some images still need updating":"Load Teams emoji once","Open Emoji → Travel and places in a Teams chat. Then quit Teams completely and wait for EmoteSwap. No message is needed.","Scan again","scan");
  if(!scanOK||!r)return step(2,"Check Teams","Scan before installing. A new Teams profile may need one smiley inserted and cleared in a draft first.","Scan Teams","scan");
  if($("apply").disabled)return step(2,"Check the scan results","Resolve any issues below and scan again.","Scan again","scan");
  return step(3,"Install the approved emoji","Keep Teams closed while EmoteSwap saves the originals and prepares your images.","Apply approved emoji","apply");
}
on("guideSkip",()=>{skipAuto=true;guide(state)});
let deferredVersion="";
on("updateLater",()=>{deferredVersion=state.AppUpdate;show("appUpdate",false)});
on("getUpdate",()=>act("getUpdate",{Code:state.AppUpdate},"Preparing the verified installer…"));
function update(v){
  show("appUpdate",!!v.AppUpdate&&v.AppUpdate!==deferredVersion);
  say("updateTitle","EmoteSwap "+(v.AppUpdate||"")+" is available");
  say("updateHelp",mac?"Show the verified ZIP in Finder. Quit EmoteSwap, unzip it and open Setup. Your settings stay in place.":"Show the verified installer in Explorer. Close EmoteSwap and run Setup to keep your settings.");
  const old=state,changed=!old||v.Revision!==old.Revision||v.Approved!==old.Approved;
  state=v;
  if(changed){pictures={};filterRev="";scanOK=false;if(!old?.Approved||!v.Approved)page="library"}
  say("role",v.Role||(v.Approved?(v.Ready?"Contributor":"Viewer"):"Windows beta"));
  say("syncStatus",v.Signed?"Library verified":v.Refreshing?"Checking library":v.Approved?"Sync paused":"No library yet");
  $("syncStatus").classList.toggle("ok",v.Signed);
  say("teams",v.Stopped?"Teams closed":"Teams open or closing");
  $("teams").classList.toggle("ok",v.Stopped);
  say("autoStatus",v.Auto?"Auto-apply on quit":"Keep open to sync");
  show("notice",!!v.Notice);say("notice",v.Notice);
  if(v.Approved&&!old&&mac&&!v.Connected)page="setup";
  show("problem",!!v.Problem);say("problem",v.Problem);
  say("folderName",v.Approved);say("finger",v.Publisher);
  say("inboxName",v.InboxNote||v.Inbox||"No folder selected");
  say("inboxWhy",v.InboxNote||(!v.Signed?"Refresh the approved folder first.":"Use the separate shared folder with edit access. Your approved library stays read-only."));
  show("needInbox",!v.Ready);show("suggestForm",v.Ready);show("unlinkInbox",!!v.Inbox);
  $("chooseInbox").disabled=!v.Signed;
  if(v.Ready&&page==="suggest"&&(!old?.Ready||!formRev))resetForm();
  show("autoPanel",!!v.Approved);show("apply",!!v.Approved);
  say("setupIntro",v.Approved?"Applies the approved images on this PC. Teams updates and cache cleanup can remove them.":"Read-only test of the first 20 Travel and places emoji. Connect a verified library to apply changes.");
  $("scan").disabled=!v.Stopped||!!v.Approved&&!v.Signed;
  $("restore").disabled=!v.Stopped;
  $("auto").disabled=!v.CanAuto||!v.Signed&&!v.Auto;
  $("auto").checked=v.Auto;
  say("autoText",v.CanAuto?"Checks every 15 seconds while EmoteSwap is open or minimized.":"Available after the first manual install. Leave EmoteSwap open or minimized.");
  displayReport(v.Result);
  $("apply").disabled=!v.Stopped||!v.Signed||!scanOK||!v.Result||(!v.Result.Matched&&!v.Result.Current&&v.Result.Layout==="Block files");
  if(mac){
    review(v);
    say("setupIntro",v.Status);
    say("autoText","Checks every 15 seconds while EmoteSwap is running. Only approved changes install automatically.");
    $("scan").disabled=!v.Connected;
    $("apply").disabled=!v.Stopped||!v.Signed||!v.Connected;
    $("restore").disabled=!v.Stopped||!v.Connected||!v.Backup;
    if(v.Result)say("detail",v.Result.Summary);
    if(v.Busy||v.Restarting||!previousRequest)
      progress(v.Busy||v.Restarting?((v.Status||"Checking emoji…")+(v.Progress>0?" · "+v.Progress+"%":"")):"");
  }
  const github=!!v.GitHub;
  show("switchPanel",!github);show("reconnect",!github);show("manage",!!mac&&!github);
  for(const id of ["publisherPanel","folderHint","inboxPanel"])show(id,!github);
  show("gitSuggest",github);
  show("needInbox",!github&&!v.Ready);
  say("sourceDetail",github?"Checks the main branch every five minutes. Refresh to check now. Disconnect to choose a folder instead.":"The publisher signs each update. EmoteSwap checks your folder every 15 seconds.");
  if(github){
    say("role","GitHub");
    say("setupIntro",v.Signed?v.Items.length+" emoji from GitHub · Changes apply only on this device.":"Your local images stay in place while sync is paused.");
    say("autoText",v.CanAuto?"Keep EmoteSwap running. Merged changes install when Teams closes.":"Apply once to enable automatic installs.");
    document.querySelector("#suggest .content p").textContent="Propose artwork on GitHub. Everyone can see uploads.";
  }else if(!mac) document.querySelector("#suggest .content p").textContent="The publisher reviews requests in the shared inbox.";
  guide(v);
  if(changed)go(page);
  if(v.GitHub&&v.Approved){
    if(mac&&!v.Connected&&(!old||old.Connected))go("setup");
    else if(v.PendingInstall&&v.Auto&&!v.Busy&&!v.Refreshing&&!v.Restarting&&v.Signed
        &&(!old||!old.PendingInstall||!old.Signed||old.Busy||old.Revision!==v.Revision)&&page==="library")go("setup");
  }
}
on("refresh",()=>{deferredVersion="";act("refresh")});
function chooseGitHub(){
  if(!state?.Approved){
    justConnected=true;
    return act("github",{Enabled:true},"Downloading the GitHub library…");
  }
  ask("Follow SimonLhoest/EmoteSwap?", "Trust the public main branch for emoji images. EmoteSwap checks GitHub every five minutes. GitHub Releases will provide app updates. This replaces the folder connection on this device. Existing backups stay local. Automatic installs only run with Teams closed.", "Use GitHub", ()=>{
    justConnected=true;act("github",{},"Checking GitHub and downloading emoji…");
  });
}
on("github",chooseGitHub);
on("switchGitHub",chooseGitHub);
on("connect",()=>{
  if(mac){justConnected=true;return act("connect")}
  const Code=$("code").value.trim();
  if(!/^[0-9A-Fa-f]{32}$/.test(Code.replace(/[\s-]/g,""))){toast("Paste all eight groups of the publisher code.",true);$("code").focus();return}
  justConnected=true;act("connect",{Code},"Verifying the approved library…");
});
on("reconnect",()=>act("connect",{Code:state.Publisher},"Verifying the approved library…"));
on("chooseInbox",()=>act("inbox",{},"Checking the suggestions folder…"));
on("unlinkInbox",()=>act("unlinkInbox"));
on("disconnect",()=>mac?act("disconnect"):ask("Disconnect from this library?","Sync will stop. Existing pictures stay on this PC until you restore them. Local backups are kept.","Disconnect",()=>act("disconnect")));
on("scan",()=>{scanOK=false;act("scan",{},"Scanning local Teams emoji…")});
on("apply",()=>{
  if(mac)return act("apply",{},"Preparing local images…");
  const msg=state.Result.Layout==="Block files"?"This PC has fixed-size images. Expect mostly still replacements, including for animated emoji.":"Compatible public images will be updated in all six sizes when possible.";
  ask("Apply approved emoji?",msg+" Originals are saved on this PC. Keep Teams closed until verification finishes.","Apply",()=>act("apply",{},"Preparing local images…"))
});
on("restore",()=>mac?act("restore",{},"Restoring originals…"):ask("Restore original Teams images?","This pauses automatic installs and reverses the matching changes on this PC. Your shared library stays as it is.","Restore",()=>act("restore",{},"Restoring saved images…")));
on("copyMissing",()=>post("copyMissing"));
on("copyReport",()=>post("copyReport"));
$("auto").onchange=()=>act("auto",{Enabled:$("auto").checked},"Saving your preference…");
function options(select,keys,preferred){
  const fragment=document.createDocumentFragment();
  for(const k of keys)fragment.append(new Option(label(k),k));
  select.replaceChildren(fragment);
  if(preferred&&keys.includes(preferred))select.value=preferred;
}
function changeType(){
  const kind=$("kind").value,art=kind==="artwork";
  show("imageRow",art);show("aliasRow",art||kind==="rename");show("destRow",kind==="move");
  options($("slot"),art?ids:state.Items.map(p=>p.Slot),art?ids.find(k=>!item(k)):undefined);
  changeSlot()
}
function changeSlot(){
  const k=$("slot").value,kind=$("kind").value;
  if(kind==="move")options($("dest"),ids.filter(d=>d!==k),ids.find(d=>!item(d)));
  if(kind==="rename"||kind==="artwork"&&!draft)$("alias").value=item(k)?.Alias||"";
  describe()
}
function describe(){
  const k=$("slot").value,d=$("dest").value;
  const names={artwork:item(k)?"Replace artwork for ":"Add artwork to ",rename:"Rename the EmoteSwap alias for ",move:item(d)?"Swap with ":"Move to ",remove:"Restore the standard Teams image for "};
  const key=$("kind").value==="move"?d:k;
  say("requestSummary",k&&key?names[$("kind").value]+label(key)+".":"Choose an assigned emoji.");
  $("submit").disabled=!k||($("kind").value==="artwork"&&!draft);
}
function resetForm(){
  formRev=state.Revision;draft=false;waitForPicture++;
  $("kind").value="artwork";$("file").value="";$("animate").checked=true;$("alias").value="";
  $("preview").removeAttribute("src");post("discard");changeType();
}
$("kind").onchange=changeType;$("slot").onchange=changeSlot;$("dest").onchange=describe;
function selectFile(){
  const file=$("file").files[0],serial=++waitForPicture;
  draft=false;$("preview").removeAttribute("src");post("discard");describe();
  if(!file)return;
  if(file.size>16000000){toast("Choose an image under 16 MB.",true);return}
  const reader=new FileReader();
  reader.onload=()=>{
    if(serial!==waitForPicture)return;
    const Image=String(reader.result).split(",")[1];
    if(!$("alias").value)$("alias").value=file.name.replace(/\.[^.]+$/,"").toLowerCase().replace(/[^a-z0-9_-]+/g,"-").replace(/^[-_]+/,"").slice(0,70);
    act("picture",{Image,Animate:$("animate").checked},"Preparing a clean copy of the image…");
  };
  reader.onerror=()=>toast("Couldn’t read this image.",true);reader.readAsDataURL(file)
}
$("file").onchange=selectFile;$("animate").onchange=selectFile;
on("reset",resetForm);
on("submit",()=>{
  if(state.Revision!==formRev){toast("The library changed. Clear this form and review the latest assignments.",true);return}
  const Kind=$("kind").value,Slot=$("slot").value,Dest=$("dest").value,Alias=$("alias").value;
  if(Kind==="artwork"&&!draft){toast("Select an image first.",true);return}
  if(state.Owner){
    const details=label(Slot)+" · "+$("requestSummary").textContent+(["rename","artwork"].includes(Kind)?" Alias "+Alias+".":"");
    ask("Publish for everyone?",details+(Kind==="remove"?" All shared versions of this slot will be deleted.":" Earlier messages and reactions will also change."),"Publish",()=>act("suggest",{Kind,Slot,Dest,Alias,Release:formRev},"Publishing…"));
    return;
  }
  ask("Send this suggestion?",$("requestSummary").textContent+" Editors of the suggestions folder can see the request. Only the publisher can approve it.","Submit",()=>act("suggest",{Kind,Slot,Dest,Alias,Release:formRev},"Saving the suggestion…"))
});
let failed=false;
window.EmoteReceive=e=>{
  switch(e.Type){
    case "state":update(e.View);break;
    case "images":
      if(e.Revision!==state.Revision)break;
      for(const [k,url] of Object.entries(e.Images||{})){
        const cell=tiles[k];if(!cell)continue;
        if(!e.Text){pictures[k]=url;if(!cell.b.dataset.play)cell.im.src=url}
        else if(cell.b.dataset.play)cell.im.src=url;
      }
      break;
    case "draft":$("preview").src=e.Text;draft=true;describe();break;
    case "submitted":resetForm();go("library");toast(state.Owner?"Change published.":"Suggestion saved for review.");break;
    case "progress":progress(e.Text);break;
    case "toast":toast(e.Text);break;
    case "error":failed=true;toast(e.Text,true);break;
    case "done":
      if(e.Text==="scan"&&!failed&&state?.Result){scanOK=true;update(state)}
      if(e.Text==="apply"||e.Text==="restore"){scanOK=false;update(state)}
      if(e.Text==="connect"||e.Text==="github"){
        if(!failed&&state?.Signed&&(e.Text!=="github"||state.GitHub)){
          $("code").value="";skipAuto=false;go(justConnected?"setup":"library");
          if(justConnected&&mac&&e.Text==="github"&&!state.Connected)
            queueMicrotask(()=>{if(!working&&state?.GitHub&&!state.Connected)$("choose").click()});
        }
        justConnected=false;
      }
      if(e.Text==="inbox"&&!failed&&state?.Ready){go("suggest")}
      if(e.Text!=="tick"||!previousRequest){previousRequest=null;if(!state?.Busy&&!state?.Restarting)progress("");failed=false;}
      break;
  }
};
post("open");
setTimeout(()=>{if(!state){progress("");say("problem",mac?"Restart EmoteSwap to reload the interface.":"The local interface did not start. Restart EmoteSwap or ask IT to check WebView2.");show("problem")}},20000)
})();
