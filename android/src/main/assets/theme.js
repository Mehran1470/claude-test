// Home screen laid out like Edge Gallery.
document.head.append(Object.assign(document.createElement('style'),{textContent:`
:root{color-scheme:light dark;--bg:#fff;--fg:#1f1f1f;--sub:#444746;--card:#f0f4f9;--pri:#0b57d0;--on:#fff;--glow:#d9e6fd;--new:#eedcfb;--newfg:#41126b}
@media(prefers-color-scheme:dark){:root{--bg:#131314;--fg:#e3e3e3;--sub:#c4c7c5;--card:#1e1f20;--pri:#a8c7fa;--on:#062e6f;--glow:#16213a}}
body{background:radial-gradient(ellipse 70% 300px at 10% 340px,var(--glow),transparent) no-repeat var(--bg);color:var(--fg);padding:0 22px 30px;min-height:100vh}
#top{display:flex;align-items:center;gap:12px;height:64px;font-size:19px}#top span:first-child{font-size:26px;margin-inline-end:18px}#top svg{width:28px}
h1{font-size:30px;margin:26px 0 8px;font-weight:700;color:var(--fg)}h1 i{font-style:normal;color:var(--pri)}
h2{font-size:21px;font-weight:600;margin:26px 0 6px}p{margin:0 0 14px;line-height:1.7;color:var(--sub);font-size:15px}
.tile{background:var(--card);border-radius:24px;padding:22px;margin:0 0 10px;position:relative}
#home .wide{display:flex;gap:18px;align-items:center}.tile b{display:block;font-weight:600;font-size:17px}.tile small{color:var(--sub);font-size:13px}
.grid{display:grid;grid-template-columns:1fr 1fr;gap:14px}.grid .tile{margin:0}.grid b{margin-bottom:4px}.n{display:block;margin:28px 0 4px;color:var(--sub);font-size:13px}
.ic{width:42px;height:42px;flex:none}.new{position:absolute;top:14px;inset-inline-end:18px;background:var(--new);color:var(--newfg);border-radius:10px;padding:3px 12px;font-size:13px}
button{background:var(--pri);color:var(--on);border-radius:100px;padding:10px 18px}
select,textarea{background:var(--card);color:var(--fg);border:0}textarea{border-radius:24px;padding:14px}
pre{background:var(--card)}#bar{background:var(--card);border-radius:24px;padding:12px;margin:14px 0}#bar select{background:var(--bg);width:100%}#st{color:var(--sub);white-space:pre-wrap}`}));
const icon=(c,shape,glyph)=>`<svg class="ic" viewBox="0 0 48 48"><path fill="${c}" d="${shape}"/><g fill="none" stroke="#fff" stroke-width="2.5" stroke-linejoin="round" stroke-linecap="round">${glyph}</g></svg>`;
const hex='M21 3q3-2 6 0l15 8q3 2 3 5v16q0 3-3 5l-15 8q-3 2-6 0L6 37q-3-2-3-5V16q0-3 3-5z',blob='M12 5q6-2 12 2 6-4 12-2 9 3 7 12-2 7 0 14 2 9-7 12-6 2-12-2-6 4-12 2-9-3-7-12 2-7 0-14-2-9 7-12z',dot='M24 2a22 22 0 1 1 0 44a22 22 0 1 1 0-44',drop='M28 3c11 0 17 6 17 17 0 15-10 25-25 25C9 45 3 39 3 28 3 13 13 3 28 3z';
const cube=document.createElement('span');cube.innerHTML='<svg viewBox="250 140 680 760"><path fill="#FFC53D" d="M540 237 829 404 540 571 251 404Z"/><path fill="#F15D37" d="M251 404 540 571V893L251 726Z"/><path fill="#AC2A2E" d="M540 571 829 404V726L540 893Z"/><path fill="#FF7A45" d="M742 199l89 51v96l-89-51Z"/><path fill="#FFE27A" d="M831 148l89 51-89 51-89-51Z"/></svg>';
const h=document.querySelector('h1');h.removeAttribute('onclick');h.innerHTML='گیم <i>استودیو</i>';
const top1=document.createElement('div');top1.id='top';top1.innerHTML='<span>☰</span>';top1.append(cube.firstChild,'گیم استودیو');document.body.prepend(top1);top1.onclick=()=>go('home');
const bar=document.createElement('div');bar.id='bar';m.parentElement.before(bar);bar.append(m.parentElement,st);
const tile=(n,cls,html)=>`<div class="tile ${cls}" onclick="go('${n}')">${html}</div>`;
const card=(n,i,t,d,x='')=>tile(n,'wide',`${i}<div><b>${t}</b><small>${d}</small></div>${x}`);
home.innerHTML='<p>قدرت مدل‌های هوش مصنوعی روی خود گوشی؛ بازی بساز، تست کن و باگ‌هایش را رفع کن.</p><h2>✦ امروز Qwen را امتحان کن</h2><p>Qwen لایت و Qwen Coder آماده‌اند. در چت یا آزمایشگاه بازی امتحانشان کن.</p>'
+card('chat',icon('#4285f4',hex,'<path d="M15 16h13v9H19l-4 4zM31 21h3v13l-4-4H21"/>'),'چت با هوش مصنوعی','با مدل Qwen روی گوشی گفت‌وگو کن')
+card('skills',icon('#e0ad2b',blob,'<path d="M34 14 14 23l9 2 3 9zM14 33l5-5"/>'),'مهارت‌ها','دستورهایی که مدل موقع کار رعایت می‌کند','<span class="new">جدید</span>')
+'<h2>بقیه‌ی امکانات</h2><div class="grid">'
+tile('lab','',icon('#db4437',dot,'<path d="M19 15v18l15-9z"/>')+'<span class="n">۲ مدل</span><b>آزمایشگاه بازی</b><small>ساخت، تست و رفع باگ</small>')
+tile('games','',icon('#188038',drop,'<path d="M16 14h13l5 5v15H16zM20 34v-8h10v8"/>')+'<span class="n">ذخیره‌شده‌ها</span><b>بازی‌ها</b><small>اجرا و خروجی گرفتن</small>')+'</div>';
const go0=go;window.go=n=>{go0(n);const w=n==='chat'||n==='lab';bar.style.display=w?'':'none';h.style.display=n==='home'?'':'none'};go('home');
