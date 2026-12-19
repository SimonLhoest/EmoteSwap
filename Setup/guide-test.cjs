"use strict";
const fs=require("fs"),assert=require("assert");
const script=fs.readFileSync(__dirname+"/../SharedUI/assets/app.js","utf8");
const guideCode=script.slice(script.indexOf("let skipAuto"),script.indexOf("function update(v)"));
for(const mac of [true,false]){
 const elements={}, $=id=>elements[id]??={click(){this.onclick?.()}};
 const on=(id,fn)=>$(id).onclick=fn, say=(id,s)=>$(id).text=s, show=(id,v)=>$(id).visible=v;
 const document={querySelectorAll:()=>[]};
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
}
console.log("Setup guide checks passed");
