/// The page a computer's browser gets from the phone: the code, then one place to drop books.
enum DropPage {
    static let html = #"""
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Gleeman</title>
<style>
:root{--ink:#16211f;--soft:#76807d;--line:#e8eae7;--field:rgba(22,33,31,.07);--ok:#2d7a4f}
*{box-sizing:border-box}body{margin:0;font-family:-apple-system,system-ui,"Segoe UI",Roboto,sans-serif;color:var(--ink);background:#fff;-webkit-font-smoothing:antialiased}
main{max-width:760px;margin:0 auto;padding:40px 28px}
.brand{font:700 26px Georgia,serif;letter-spacing:.5px}.brand span{font:500 15px system-ui,sans-serif;color:var(--soft);margin-left:10px;letter-spacing:0}
.code{margin-top:40px;text-align:center}.code h2{font-size:22px;margin:0 0 6px}.code p{color:var(--soft);margin:0 0 20px}
.code input{font-size:34px;font-weight:700;letter-spacing:18px;text-align:center;width:230px;padding:10px 0 10px 18px;border:0;border-radius:14px;background:var(--field);color:var(--ink)}
.code input:focus{outline:2px solid var(--ink)}.wrong{color:#b3261e;margin-top:14px;min-height:20px}
.drop{margin-top:26px;border:2px dashed #c9cdca;border-radius:20px;height:190px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:6px;background:#fafbfa}
.drop.over{border-color:var(--ink);background:#f0f2f0}.drop b{font-size:21px}.drop span{font-size:14px;color:var(--soft);text-align:center;padding:0 20px}
.drop label{font-size:14px;font-weight:600;background:var(--field);border-radius:16px;padding:7px 15px;margin-top:8px;cursor:pointer}
.f{display:flex;align-items:center;gap:14px;padding:13px 0;border-bottom:1px solid var(--line);font-size:15px}
.f b{flex:0 0 38%;font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.bar{flex:1;height:5px;border-radius:3px;background:var(--field);overflow:hidden}.bar i{display:block;height:100%;width:0;background:var(--ink);border-radius:3px}
.f em{flex:0 0 200px;text-align:right;font-style:normal;color:var(--soft);font-size:13.5px}.f.ok .bar i{background:var(--ok)}.f.ok em{color:var(--ok)}.f.bad em{color:#b3261e}
.hide{display:none}.foot{color:var(--soft);font-size:13px;margin-top:22px}
</style>
<main>
<div class="brand">Gleeman<span>on your iPhone</span></div>
<section class="code" id="ask"><h2>Enter the code on your iPhone</h2><p>It is on Gleeman's From a computer screen.</p>
<input id="code" inputmode="numeric" maxlength="4" autocomplete="off" autofocus><div class="wrong" id="wrong"></div></section>
<section id="send" class="hide">
<div class="drop" id="drop"><b>Drop audiobooks here</b><span>M4B, M4A or MP3, or a folder of numbered files for one book</span>
<label>Or choose files<input id="pick" type="file" multiple accept=".m4b,.m4a,.mp3,.aac" hidden></label></div>
<div id="list"></div><p class="foot">Keep Gleeman open on your iPhone until your books are in. They go straight to the phone.</p>
</section></main>
<script>
let code="";const q=[];let busy=false;
const audio=n=>/\.(m4b|m4a|mp3|aac)$/i.test(n);
const $=id=>document.getElementById(id);
$("code").addEventListener("input",async e=>{const v=e.target.value.replace(/\D/g,"");e.target.value=v;if(v.length<4)return;
 const r=await fetch("/code",{method:"POST",headers:{"X-Gleeman-Code":v}});
 if(r.ok){code=v;$("ask").classList.add("hide");$("send").classList.remove("hide")}
 else{e.target.value="";$("wrong").textContent=r.status==423?"Too many wrong tries. Open the screen on your iPhone again for a new code.":"That is not the code. Try again."}});
function row(name){const d=document.createElement("div");d.className="f";d.innerHTML="<b></b><div class=bar><i></i></div><em>Waiting</em>";d.querySelector("b").textContent=name;$("list").appendChild(d);return d}
function add(files,book){const at=f=>f.at||f.name,list=files.filter(f=>audio(f.name)).sort((a,b)=>at(a).localeCompare(at(b),undefined,{numeric:true}));
 if(book&&list.length>1){const sent=Math.random().toString(36).slice(2),d=row(book+" ("+list.length+" files)");list.forEach((f,i)=>q.push({f,book,part:i+1,of:list.length,d,sent,group:true}))}
 else list.forEach(f=>q.push({f,book:"",part:1,of:1,d:row(f.name)}));
 files.filter(f=>!audio(f.name)).forEach(f=>{const d=row(f.name);d.classList.add("bad");d.querySelector("em").textContent="Not an audiobook file"});
 next()}
// A book with a part that did not arrive cannot be put together: the rest of it is not sent.
function drops(j){for(let i=q.length-1;i>=0;i--)if(q[i].d===j.d)q.splice(i,1)}
function next(){if(busy||!q.length)return;busy=true;const j=q.shift();const x=new XMLHttpRequest();
 x.open("PUT","/files?name="+encodeURIComponent(j.f.name)+"&book="+encodeURIComponent(j.book)+"&part="+j.part+"&of="+j.of+(j.sent?"&drop="+j.sent:""));
 x.setRequestHeader("X-Gleeman-Code",code);const t0=Date.now();
 x.upload.onprogress=e=>{if(!e.lengthComputable)return;const p=j.group?((j.part-1)+e.loaded/e.total)/j.of:e.loaded/e.total;
  j.d.querySelector("i").style.width=(p*100)+"%";const s=(Date.now()-t0)/1000,left=s>2&&e.loaded?Math.round((e.total-e.loaded)/(e.loaded/s)/60):null;
  j.d.querySelector("em").textContent=Math.round(p*100)+"%"+(left!=null&&!j.group?(", "+(left<1?"under a minute":left+" min")+" left"):"")};
 x.onload=()=>{busy=false;if(x.status==200){const said=x.responseText;
  if(said.startsWith("refused:")){j.d.classList.add("bad");j.d.querySelector("em").textContent=said.slice(8)}
  else if(said=="added"){j.d.classList.add("ok");j.d.querySelector("i").style.width="100%";j.d.querySelector("em").textContent="On your iPhone"}}
  else{drops(j);j.d.classList.add("bad");j.d.querySelector("em").textContent=x.status==403||x.status==423?"Code no longer right":x.status==507?"Not enough room on your iPhone":x.status==411?"This file is empty":"Could not send"}next()};
 x.onerror=()=>{busy=false;drops(j);j.d.classList.add("bad");j.d.querySelector("em").textContent="Lost the iPhone. Is Gleeman still open?";next()};
 x.send(j.f)}
async function walk(entry,path){if(entry.isFile)return new Promise(r=>entry.file(f=>{f.at=entry.fullPath;r([f])},()=>r([])));
 const reader=entry.createReader();let all=[],batch;do{batch=await new Promise(r=>reader.readEntries(r,()=>r([])));all=all.concat(batch)}while(batch.length);
 const nested=await Promise.all(all.map(e=>walk(e)));return nested.flat()}
const drop=$("drop");
["dragenter","dragover"].forEach(t=>drop.addEventListener(t,e=>{e.preventDefault();drop.classList.add("over")}));
["dragleave","drop"].forEach(t=>drop.addEventListener(t,()=>drop.classList.remove("over")));
drop.addEventListener("drop",async e=>{e.preventDefault();const loose=[];
 // All taken first: the browser empties the list as soon as anything is waited for.
 const dropped=[...e.dataTransfer.items].map(i=>i.webkitGetAsEntry&&i.webkitGetAsEntry()).filter(Boolean);
 for(const entry of dropped){if(entry.isDirectory)add(await walk(entry),entry.name);
  else{const f=await new Promise(r=>entry.file(r,()=>r(null)));if(f)loose.push(f)}}
 if(loose.length)add(loose,"")});
$("pick").addEventListener("change",e=>{add([...e.target.files],"");e.target.value=""});
</script></html>
"""#
}
