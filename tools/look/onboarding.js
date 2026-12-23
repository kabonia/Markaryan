const {chromium}=require('playwright');
// Выноски поверх макета: числа — пример, состояние — значком и цветом. Снимки — в build/look/out/onb.
const path=require('path'),ROOT=path.resolve(__dirname,'../..'),D='file://'+ROOT+'/Markaryan/DemoRenders/',OUT=ROOT+'/build/look/out/onb';
const G='#1E7443',Y='#E0AC00',Rr='#C22F2F',N='#62656A';
const S={obmer:{living:{t:'28,4 м²'},bed:{t:'17,6 м²'},kitchen:{t:'14,2 м²'},bath:{t:'5,1 м²'},hall:{t:'7,3 м²'},closet:{t:'1,4 м²'}},
smeta:{living:{t:'1,5 млн'},bed:{t:'0,9 млн'},kitchen:{t:'1,3 млн'},bath:{t:'0,7 млн'},hall:{t:'0,3 млн'},closet:{t:'0,1 млн'}},
zakupka:{living:{i:'ok',t:'42<small>/42</small>',c:G},bed:{i:'ok',t:'31<small>/31</small>',c:G},kitchen:{i:'go',t:'38<small>/45</small>',c:Y},bath:{i:'go',t:'22<small>/34</small>',c:Y},hall:{i:'go',t:'12<small>/20</small>',c:Y},closet:{i:'wt',t:'3<small>/8</small>',c:N}},
remont:{living:{i:'ok',t:'100 %',c:G},bed:{i:'go',t:'60 %',c:Y},kitchen:{i:'go',t:'90 %',c:Y},bath:{i:'no',t:'15 %',c:Rr},hall:{i:'go',t:'40 %',c:Y},closet:{i:'wt',t:'0 %',c:N}},
priemka:{living:{i:'ok',t:'14<small>/14</small>',c:G},bed:{i:'ok',t:'10<small>/10</small>',c:G},kitchen:{i:'wt',t:'0<small>/16</small>',c:N},bath:{i:'no',t:'9<small>/12</small>',c:Rr},hall:{i:'wt',t:'0<small>/8</small>',c:N},closet:{i:'wt',t:'0<small>/4</small>',c:N}},
dizain:{living:{img:D+'demo-apt-5.jpg',c:'#17181A'},bed:{img:D+'demo-apt-6.jpg'},kitchen:{img:D+'demo-apt-2.jpg'},hall:{img:D+'demo-apt-0.jpg'}}};
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1040,height:533}});await p.goto('file://'+__dirname+'/onboarding.html');for(const[k,v]of Object.entries(S)){await p.evaluate(([v,s])=>go(v,s),[v,k=='dizain'?{living:[120,432],bed:[120,112],kitchen:[850,92],hall:[905,400]}:{}]);await p.waitForTimeout(350);await p.screenshot({path:OUT+`/onb-${k}.png`})}await b.close()})()
