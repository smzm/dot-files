// Run with: node scripts/tests/markdown_live.test.js
// Checks that the live-preview renderer keeps every source character.
const fs=require('fs');
const code=fs.readFileSync(__dirname + '/../../widgets/MarkdownLive.js','utf8').replace('.pragma library','');
const M=new Function(code+';return {toHtml}')();
const pal={text:'#f5f5f7',muted:'#a1a1a6',accent:'#0a84ff',bg:'#1c1c1e',codeBg:'#2c2c2e',markBg:'#5c4b00'};
function plain(html){
  const ps=[...html.matchAll(/<(?:p|li) [^>]*>(.*?)<\/(?:p|li)>/gs)].map(m=>m[1]);
  return ps.map(p=>p==='<br>'?'':p.replace(/<[^>]+>/g,'').replace(/&lt;/g,'<').replace(/&gt;/g,'>').replace(/&amp;/g,'&')).join('\n');
}
const cases=[
 '**sad**','**sad*','hello **bold** and *it* and ~~x~~ ==m== `code` [a](http://x.y?a=1&b=2)',
 '# Title','## Two words here','- item **b**','1. one\n2. two','> quote *i*','- [x] done\n- [ ] todo',
 'snake_case_word and _it_','a < b && c > d','\n\n','para\n\n','','   spaced   out  ',
 '```js\nlet a = **x**\n```\ntail','***both***','**a *nested* b**','\\*not\\*','---','tab\there',
 '**unclosed','* ','- ','  - nested','a\n- b\nc','a * b * c','``dbl `tick` ``'
];
let bad=0;
for(const c of cases){
  for(const caret of [-1,0,3,c.length]){
    const h=M.toHtml(c,caret,pal,{});
    if(plain(h)!==c){bad++;console.log('MISMATCH',JSON.stringify(c),caret,JSON.stringify(plain(h)));}
  }
}
console.log('bad',bad);
console.log(M.toHtml('**sad** and *x*',-1,pal,{}));
console.log(M.toHtml('**sad**',3,pal,{}));
console.log(M.toHtml('# H\n[a](u)',-1,pal,{links:true,dropTrailing:true}));
console.log(M.toHtml('x\n\n',-1,pal,{dropTrailing:true}));
console.log(M.toHtml('a *x* _y_ **b**',-1,pal,{}).replace(/margin[^"]*"/,'"'));
for (const c of ['*x*','a *b* c','_y_','**a**b','x**y**z']) console.log(c, (M.toHtml(c,-1,pal,{}).match(/font-(weight:bold|style:italic)/g)||[]).join(','));
