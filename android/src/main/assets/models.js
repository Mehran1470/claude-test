const URLS={
  lite:'https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q6_K.gguf',
  coder:'https://huggingface.co/bartowski/Qwen2.5-Coder-3B-Instruct-GGUF/resolve/main/Qwen2.5-Coder-3B-Instruct-Q6_K.gguf'
};
m.options[0].text='Qwen لایت (حدود ۵۰۰ مگ)';
m.options[1].text='Qwen Coder (حدود ۲٫۵ گیگ)';
const dlb=document.createElement('button');dlb.textContent='دانلود مدل';
dlb.onclick=()=>{B('dl',m.value+'|'+URLS[m.value]);status('دانلود شروع شد…')};
m.after(' ',dlb);
setInterval(()=>{for(const n in URLS){const r=B('prog',n);if(!r)continue;
  status(r==='done'?'دانلود '+n+' تمام شد؛ «روشن کردن» را بزن':r==='fail'?'دانلود '+n+' ناموفق بود':'دانلود '+n+': '+r+' مگابایت')}},3000);
document.body.append(Object.assign(document.createElement('script'),{src:'theme.js'}));
