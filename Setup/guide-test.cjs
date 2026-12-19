"use strict";
const fs=require("fs"),assert=require("assert");
const script=fs.readFileSync(__dirname+"/../SharedUI/assets/app.js","utf8");
const guideCode=script.slice(script.indexOf("let skipAuto"),script.indexOf("function update(v)"));
for(const mac of [true,false]){
 const elements={}, $=id=>elements[id]??={click(){this.onclick?.()}};
 const on=(id,fn)=>$(id).onclick=fn, say=(id,s)=>$(id).text=s, show=(id,v)=>$(id).visible=v;
 const document={querySelectorAll:()=>[]};
 let confirmation,action;
 const ask=(title,text,label,yes)=>{confirmation={title,yes}},act=target=>action=target;
 let state={Approved:"Library",Signed:true,Stopped:false},scanOK=false;
 const guide=eval(guideCode+"\nguide");
 const check=title=>{guide(state);assert.equal($("guideTitle").text,title)};
 if(mac)check("Connect Teams");
 state.Connected=true;
 check("Quit Teams");
 state.Stopped=true;
 check("Check Teams");
 state.Result={Current:0,Matched:0,Available:20};scanOK=true;
 check("Install the approved emoji");
 scanOK=false;state.Result={Current:252,Matched:20,Available:20};state.CanAuto=true;
 check("Keep emoji up to date");
 $("guideSkip").click();check("Your emoji are installed");
 state.Signed=false;check("Check your library");
 state={Approved:"Public",GitHub:true,Signed:false,Refreshing:true,Auto:true,CanAuto:true,PendingInstall:true};
 check("Checking GitHub");
 state.Refreshing=false;check("GitHub sync paused");
 state.Signed=true;
 if(mac)check("Connect Teams");
 state.Connected=true;
 check(mac?"Restart Teams":"Quit Teams");
 if(mac){
   $("guideNext").click();assert.equal(confirmation.title,"Restart Teams now?");
   assert.equal(action,undefined);confirmation.yes();assert.equal(action,"restartTeams");
   state.Restarting=true;check("Restarting Teams");state.Restarting=false;
 }else{
   state.PreviouslyVerified=true;check("Quit Teams");
   state.PendingInstall=false;check("Last install verified");state.PendingInstall=true;
 }
 state.Stopped=true;check("Installing emoji");
 state.Busy=true;check("Checking your emoji");state.Busy=false;
 state.InstallIssue="Open the emoji picker once.";check("Check Teams setup");
 assert.equal($("guideDetail").text,state.InstallIssue);state.InstallIssue="";
 state.PendingInstall=false;state.Result={Current:24,Available:1,Matched:1,Incomplete:1};
 check("Some images still need updating");
 state.Result.Incomplete=0;check("Your emoji are installed");
 state.Result={Current:0,Available:0,Matched:0};check("Library is empty");
 state.PendingInstall=true;check("Installing emoji");
 state.Stopped=false;check(mac?"Restart Teams":"Quit Teams");
}
console.log("Setup guide checks passed");
