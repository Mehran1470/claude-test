// Look modelled on the Edge Gallery home screen: its colors, big two-tone title and 24px cards.
document.head.append(Object.assign(document.createElement('style'),{textContent:`
:root{color-scheme:light dark;--bg:#fff;--fg:#1f1f1f;--sub:#444746;--card:#f0f4f9;--pri:#0b57d0;--on:#fff}
@media(prefers-color-scheme:dark){:root{--bg:#131314;--fg:#e3e3e3;--sub:#c4c7c5;--card:#1e1f20;--pri:#a8c7fa;--on:#062e6f}}
body{background:var(--bg);color:var(--fg);padding:20px}
h1{font-size:40px;line-height:1.25;margin:28px 0 12px;color:var(--fg);font-weight:500}h1 span{display:block;color:var(--pri)}
.intro{color:var(--sub);margin-bottom:20px}
#home.on{display:grid;grid-template-columns:1fr 1fr;gap:12px}#home .intro{grid-column:1/-1}
.tile{background:var(--card);border-radius:24px;padding:20px;margin:0 0 12px}#home .tile{margin:0;min-height:130px}
.tile b{display:block;font-weight:500;margin-top:16px}.tile small{color:var(--sub);font-size:13px}.ico{font-size:34px}
button{background:var(--pri);color:var(--on);border-radius:100px;padding:10px 18px}
select,textarea{background:var(--card);color:var(--fg);border:0}textarea{border-radius:24px;padding:14px}
pre{background:var(--card)}#bar{background:var(--card);border-radius:24px;padding:12px;margin-bottom:12px}#bar select{background:var(--bg);width:100%}
#st{color:var(--sub);white-space:pre-wrap}`}));
const h=document.querySelector('h1');h.innerHTML='کالا<span>گیم استودیو</span>';
const bar=document.createElement('div');bar.id='bar';m.parentElement.before(bar);bar.append(m.parentElement,st);
[['💬','چت با هوش مصنوعی','گفت‌وگو با مدل محلی'],['🧩','مهارت‌ها','دستورهای مدل'],['🎮','آزمایشگاه بازی','ساخت، تست و رفع باگ'],['💾','بازی‌ها','ذخیره‌شده‌ها']]
.forEach(([i,t,d],k)=>{document.querySelectorAll('#home .tile')[k].innerHTML=`<span class="ico">${i}</span><b>${t}</b><small>${d}</small>`});
home.insertAdjacentHTML('afterbegin','<div class="intro">بازی بساز و تست کن، کاملاً روی گوشی</div>');
const go0=go;window.go=n=>{go0(n);bar.style.display=n==='chat'||n==='lab'?'':'none'};go('home');
