// Картинка системного экрана запуска: тот же сложенный метр, что рисует RulerHouseView в начале ролика, название и пустая линейка.
// Размеры — из LaunchMark (Markaryan/Core/FoldingRuler.swift). Запуск: node tools/media/launch-mark.js Markaryan/Assets.xcassets/LaunchMark.imageset
// Нужны Google Chrome (или CHROME=путь) и шрифт Inter Display.
const fs=require('fs');const {execFileSync}=require('child_process');
const out=process.argv[2];fs.mkdirSync(out,{recursive:true});
const names={ru:'СтройПлан',en:'BuildPlan',es:'PlanObra','zh-Hans':'建筑规划'};
function html(lang,dark,base,scale){
const K=base/212;
return `<!doctype html><meta charset=utf8><style>html,body{margin:0;background:transparent}
#t{position:absolute;left:0;width:${320*K}px;text-align:center;white-space:nowrap;font:900 ${40*K}px/ ${48*K}px "Inter Display","Inter","WenQuanYi Zen Hei";letter-spacing:${-1.2*K}px;top:${(12+317+26)*K}px;color:${dark?'#F5F5F2':'#17181A'}}
#t.zh{letter-spacing:0;-webkit-text-stroke:${1.5*K}px ${dark?'#F5F5F2':'#17181A'};paint-order:stroke;font-size:${36*K}px}
#t b{font-weight:900;color:${dark?'#FFC400':'#17181A'};font-family:"Inter Display";-webkit-text-stroke:0;font-size:${40*K}px;letter-spacing:${-1.2*K}px}
canvas{position:absolute;left:0;top:0;width:${320*K}px;height:${500*K}px}</style><canvas id=c width=${Math.round(320*K*scale)} height=${Math.round(500*K*scale)}></canvas><div id=t class=${lang.slice(0,2)}>${names[lang]}<b>&nbsp;3D</b></div><script>
const dark=${dark},B=${base},K=${K},S=${scale},c=document.getElementById('c').getContext('2d');c.scale(S,S);
const L=[.82,.686,.686,.82,1],W=.205,A=[90,-90,-270,-450,-630]; // FoldingRuler.pose(at: 0): каждое звено лежит на предыдущем
const cx=160*K,cy=(12+317/2)*K;let p=[[0,-.5]];L.forEach((l,i)=>{const a=A[i]*Math.PI/180,q=p[i];p.push([q[0]+l*Math.cos(a),q[1]+l*Math.sin(a)])});
const P=q=>[cx+q[0]*B,cy-q[1]*B];const h=W*B;
function rr(x,y,w,ht,r){c.beginPath();c.roundRect(x,y,w,ht,r)}
function shadow(i){const [x,y]=P(p[i]);c.save();const o=document.createElement('canvas');
 c.translate(x+B*.017,y+B*.034);c.rotate(-A[i]*Math.PI/180);c.filter='blur('+(B*.02*S)+'px)';c.fillStyle=dark?'rgba(0,0,0,.6)':'rgba(90,55,0,.42)';rr(-h/2,-h/2,L[i]*B+h,h,h/2);c.fill();c.restore()}
function link(i){const [x,y]=P(p[i]),len=L[i]*B,w=len+h;c.save();c.translate(x,y);c.rotate(-A[i]*Math.PI/180);c.translate(-h/2,-h/2);
 rr(.5,.5,w-1,h-1,(h-1)/2);c.save();c.clip();const g=c.createLinearGradient(0,0,0,h);(dark?['#FFD24A','#FCC21A','#F2B300','#C99200']:['#3A3C40','#2A2C2F','#212326','#17181A']).forEach((t,k)=>g.addColorStop([0,.08,.9,1][k],t));c.fillStyle=g;c.fillRect(0,0,w,h);c.restore();
 c.fillStyle=dark?'#17181A':'rgba(245,245,240,.92)';const st=.02*B,n=Math.trunc((len-.15*B)/st),s0=h/2+(len-n*st)/2,e=.0125*B;
 for(let k=0;k<=n;k++){const d=Math.abs(k-Math.trunc(n/2)),tall=(d%10==0?.058:d%5==0?.040:.024)*B,th=(d%10==0?.0062:.0044)*B,X=s0+k*st-th/2;c.fillRect(X,e,th,tall);c.fillRect(X,h-e-tall,th,tall)}c.restore()}
function rivet(j){const [x,y]=P(p[j]),r=.056*B;c.fillStyle=dark?'#2A2C2F':'#0E0F10';c.beginPath();c.arc(x,y,r,0,7);c.fill();
 const g=c.createConicGradient(Math.atan2(-.34,.5),x,y),t=['#F4F4F2','#9A9DA1','#D9DADB','#7D8084','#EDEDEC','#94979B','#CFD0D2','#76797D','#F4F4F2'];t.forEach((q,k)=>g.addColorStop(k/8,q));c.fillStyle=g;c.beginPath();c.arc(x,y,r*.8,0,7);c.fill();
 c.fillStyle='rgba(23,24,26,.28)';c.beginPath();c.arc(x,y,r*.3,0,7);c.fill()}
[[0,[]],[3,[]],[2,[3]],[1,[2,1]],[4,[4,5]]].forEach(([i,j])=>{shadow(i);link(i);j.forEach(rivet)});
// линейка: деления и пустая полоса (заполнение рисует приложение)
const ink=dark?'245,245,242':'23,24,26',rx=(160-105)*K,ry=(12+317+30+48+18)*K,rw=210*K;
c.fillStyle='rgba('+ink+',.18)';c.fillRect(rx,ry+16*K,rw,7*K);
c.fillStyle='rgb('+ink+')';for(let k=0;k<=10;k++)c.fillRect(rx+k*(rw-2*K)/10,ry,2*K,(k%5==0?13:8)*K);
</script>`}
const images=[];
for(const [idiom,base,scales] of [['iphone',212,[2,3]],['ipad',300,[2]]])for(const dark of [false,true])for(const lang of Object.keys(names))for(const s of scales){
 const f=`mark-${idiom}${dark?'-dark':''}-${lang}@${s}x.png`,h=require('os').tmpdir()+'/launch-mark.html',K=base/212;
 fs.writeFileSync(h,html(lang,dark,base,s));
 execFileSync(process.env.CHROME||'google-chrome',['--headless=new','--no-sandbox','--disable-gpu','--hide-scrollbars','--default-background-color=00000000',`--force-device-scale-factor=${s}`,`--window-size=${Math.round(320*K)},${Math.round(500*K)}`,'--virtual-time-budget=1500',`--screenshot=${out}/${f}`,'file://'+h],{stdio:'ignore'});
 const it={filename:f,idiom,scale:s+'x'};if(dark)it.appearances=[{appearance:'luminosity',value:'dark'}];
 if(lang!='ru')it.locale=lang;images.push(it);
}
fs.writeFileSync(out+'/Contents.json',JSON.stringify({images,info:{author:'xcode',version:1},properties:{localizable:true}},null,2)+'\n');
