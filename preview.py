from pathlib import Path
src=Path('watch-apps/sample/entry/src/main/js/default/pages/main')
js=(src/'main.js').read_text('utf-8').split('bridge.js\';')[1].replace('export default','const page =')
css=(src/'main.css').read_text('utf-8')
markup=(src/'main.hml').read_text('utf-8')
import json,re
def bind(m):
 expr=m.group(1)
 return '${'+re.sub(r"\b(screen|result|x|o|note|items|title|lines|letters|draft|cells|keys)\b",r'a.\1',expr)+'}'
markup=re.sub(r'\{\{(.*?)\}\}',bind,markup).replace(' onclick=', ' data-action=')
html="""<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Pocket GT • Демо</title>
<style>body{margin:0;background:#101820;color:white;font:16px system-ui;display:grid;place-items:center;min-height:100vh}main{text-align:center}div,text{display:flex;box-sizing:border-box}text{display:block;overflow:hidden}div[data-action]{cursor:pointer}div[data-action]:hover{filter:brightness(1.35)}div[data-action]:active{transform:scale(.94)}.root{border-radius:50%;overflow:hidden;box-shadow:0 0 0 9px #43515a,0 0 0 14px #222a33,0 20px 46px #0009;margin:32px auto}p{color:#97b7be}"""+css+""" [if=false]{display:none} @media(max-width:500px){main{zoom:0.72}}</style>
<main><h1>Pocket GT</h1><section></section><p>Демо на ПК • Чаты вымышлены<br>Сообщения остаются в этой вкладке</p></main>
<script>
const log=[['Аня: Идём гулять?','Я: Да, через час'],['Саша: Ещё партию?'],['Дом: Купи хлеб'],['Я: Заметка']];
let receive;
const bridge={listen(f){receive=f},start(){},send(m,done){
 done(true);
 const response={t:'gt',n:m.n}
 if(m.t==='list'){response.items=['Аня','Саша','Дом','Избранное'].map((title,i)=>({title,id:String(i)})).slice(m.p*3,m.p*3+3);response.more=!m.p}
 if(m.t==='read'){const rows=log[m.id].slice().reverse();response.lines=rows.slice(m.p*2,m.p*2+2).reverse();response.more=rows.length>m.p*2+2}
 if(m.t==='send'){log[m.id].push('Я: '+m.body);response.sent=true}
 receive(response)
}}
"""+js+"""
const a=Object.assign(page,page.data);
a.onInit();
function draw(){
document.querySelector('section').innerHTML=`"""+markup+"""`;
document.querySelectorAll('[data-action]').forEach(el=>el.onclick=()=>{a[el.dataset.action]();draw()});
}
draw()
</script></html>"""
Path('../../outputs/PocketGT-demo.html').write_text(html,encoding='utf8')

