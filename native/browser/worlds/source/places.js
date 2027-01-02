import * as T from 'three';
import { Reflector } from 'three/examples/jsm/objects/Reflector.js';
import { EffectComposer } from 'three/examples/jsm/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/examples/jsm/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/examples/jsm/postprocessing/UnrealBloomPass.js';
import { OutputPass } from 'three/examples/jsm/postprocessing/OutputPass.js';
let seed=7; const R=()=>{seed=(seed*16807)%2147483647;return seed/2147483647}, pick=a=>a[Math.floor(R()*a.length)], rr=(a,b)=>a+(b-a)*R();
const cv=(w,h)=>{const c=document.createElement('canvas');c.width=w;c.height=h;return [c,c.getContext('2d')]};
export const tex={};
function grime(g,w,h,n,a){for(let i=0;i<n;i++){const x=R()*w,y=R()*h,l=rr(20,160);const G=g.createLinearGradient(0,y,0,y+l);G.addColorStop(0,`rgba(0,0,0,${a*R()})`);G.addColorStop(1,'rgba(0,0,0,0)');g.fillStyle=G;g.fillRect(x,y,rr(2,14),l)}}
function facade(name,wall,cols,rows,warm,share){const [c,g]=cv(1024,1024);g.fillStyle=wall;g.fillRect(0,0,1024,1024);
 const W=1024/cols,H=1024/rows;
 for(let y=0;y<rows;y++){g.fillStyle='rgba(255,255,255,.035)';g.fillRect(0,y*H,1024,H*.10);g.fillStyle='rgba(0,0,0,.4)';g.fillRect(0,y*H+H*.10,1024,5);
  let shared=null;for(let x=0;x<cols;x++){const X=x*W+W*.16,Y=y*H+H*.24,w=W*.68,h=H*.58,on=R()<share;
   g.fillStyle='rgba(0,0,0,.55)';g.fillRect(X-5,Y-5,w+10,h+10);
   if(on){const tone=pick(warm),G=g.createLinearGradient(0,Y,0,Y+h);G.addColorStop(0,tone[0]);G.addColorStop(1,tone[1]);g.save();g.beginPath();g.rect(X,Y,w,h);g.clip();g.fillStyle=G;g.fillRect(X,Y,w,h);
     g.fillStyle='rgba(255,255,255,.45)';g.beginPath();g.ellipse(X+w*rr(.2,.8),Y+h*.08,w*.16,h*.07,0,0,7);g.fill();
     const k=R();g.fillStyle='rgba(0,0,0,.55)';
     if(k<.3){const o=rr(.2,.5);g.fillStyle='rgba(20,8,20,.6)';g.fillRect(X,Y,w*o,h);for(let i=0;i<6;i++){g.fillStyle='rgba(0,0,0,.18)';g.fillRect(X+w*o*i/6,Y,3,h)}}
     else if(k<.5){for(let i=0;i<9;i++)g.fillRect(X,Y+h*i/9,w,h/22)}
     else if(k<.66){const px=X+w*rr(.25,.75);g.beginPath();g.arc(px,Y+h*.45,h*.12,0,7);g.fill();g.beginPath();g.ellipse(px,Y+h*.95,h*.24,h*.42,0,0,7);g.fill()}
     else if(k<.85){g.fillRect(X+w*.08,Y+h*.62,w*.4,h*.05);for(let i=0;i<5;i++)g.fillRect(X+w*(.1+i*.07),Y+h*rr(.42,.5),w*.045,h*.2)}
     g.restore()}
   else{const G=g.createLinearGradient(X,Y,X+w,Y+h);G.addColorStop(0,'#141a2c');G.addColorStop(.5,'#1d2540');G.addColorStop(.52,'#0d1120');G.addColorStop(1,'#0a0d18');g.fillStyle=G;g.fillRect(X,Y,w,h)}
   g.fillStyle='rgba(8,8,14,.95)';g.fillRect(X+w/2-2,Y,4,h);g.fillStyle='rgba(120,120,150,.22)';g.fillRect(X-6,Y+h+4,w+12,5);
   if(R()<.22){g.fillStyle='#2b2d38';g.fillRect(X+w*.15,Y+h+10,w*.42,H*.11);g.fillStyle='#14151c';g.beginPath();g.arc(X+w*.3,Y+h+10+H*.055,H*.04,0,7);g.fill()}}}
 for(let i=0;i<3;i++){const x=Math.floor(R()*cols)*W+W*.03;g.fillStyle='rgba(60,62,80,.7)';g.fillRect(x,0,7,1024)}
 grime(g,1024,1024,130,.4);tex[name]=c}
const warm=[['#ffd9a0','#c06a2c'],['#ffe9c8','#d08c4a'],['#ffc27a','#8c3f1c']],cool=[['#d8f1ff','#4f8fc0'],['#bfe0ff','#36629c']],odd=[['#ff9ad8','#8a1f6a'],['#9dffe8','#1b7a78']];
facade('f0','#1b1826',8,8,[...warm,...warm,...cool],.42);facade('f1','#141b28',6,9,[...cool,...cool,...warm],.36);facade('f2','#251722',7,7,[...warm,...odd],.46);facade('f3','#10131d',12,10,[...cool,...warm],.30);
function shop(name,tone,word,kind){const [c,g]=cv(1024,512);g.fillStyle='#0d0b12';g.fillRect(0,0,1024,512);
 const G=g.createLinearGradient(0,150,0,512);G.addColorStop(0,'#fff3dc');G.addColorStop(.35,tone);G.addColorStop(1,'#2a1016');g.fillStyle=G;g.fillRect(40,160,944,330);
 for(let i=0;i<8;i++){g.fillStyle='rgba(15,8,14,.85)';g.fillRect(40+i*118,160,9,330)}
 for(let i=0;i<22;i++){g.fillStyle=`hsla(${R()*360},70%,${rr(30,65)}%,.75)`;g.fillRect(60+R()*890,rr(300,400),rr(14,34),rr(24,60))}
 for(let i=0;i<4;i++){const x=rr(120,900);g.fillStyle='rgba(14,6,12,.9)';g.beginPath();g.arc(x,316,24,0,7);g.fill();g.beginPath();g.ellipse(x,430,48,94,0,0,7);g.fill()}
 g.fillStyle='#17131f';g.fillRect(20,20,984,122);g.shadowColor=tone;g.shadowBlur=36;g.fillStyle='#fff';g.font='900 92px "Noto Sans CJK JP"';g.textAlign='center';g.textBaseline='middle';g.fillText(word,512,82);g.fillText(word,512,82);g.shadowBlur=0;
 if(kind){for(let i=0;i<7;i++){g.fillStyle=i%2?'#7a1522':'#8f1c2a';g.fillRect(60+i*130,150,122,86)}}
 grime(g,1024,512,40,.35);tex[name]=c}
shop('s0','#ffab4a','ラーメン 24H',1);shop('s1','#4fd8ff','OCEAN MART',0);shop('s2','#ff5fae','ASHA CLUB',0);shop('s3','#ffd36a','釣り FISHERMAN',1);
function vend(name,body,trim){const [c,g]=cv(256,512);g.fillStyle=body;g.fillRect(0,0,256,512);g.fillStyle=trim;g.fillRect(0,0,256,40);const G=g.createLinearGradient(0,50,0,330);G.addColorStop(0,'#ffffff');G.addColorStop(1,'#cfe6ff');g.fillStyle=G;g.fillRect(20,54,216,270);for(let y=0;y<3;y++){for(let x=0;x<7;x++){g.fillStyle=`hsl(${R()*360},75%,${rr(35,55)}%)`;g.fillRect(28+x*29,72+y*86,20,50);g.fillStyle='#ddd';g.fillRect(30+x*29,66+y*86,16,7)}g.fillStyle='#39404d';g.fillRect(20,126+y*86,216,8);for(let x=0;x<7;x++){g.fillStyle='#ff4d5e';g.fillRect(33+x*29,128+y*86,10,4)}}g.fillStyle='#0c0c12';g.fillRect(40,408,176,54);g.fillStyle='#e8e8ee';g.fillRect(176,344,46,40);g.fillStyle='rgba(0,0,0,.25)';g.fillRect(0,480,256,32);tex[name]=c}
vend('v0','#a01c2c','#e8455a');vend('v1','#1a4a9a','#4a9aff');
function tall(name,word,tone,back){const [c,g]=cv(256,1024);g.fillStyle=back;g.fillRect(0,0,256,1024);g.strokeStyle=tone;g.lineWidth=12;g.shadowColor=tone;g.shadowBlur=30;g.strokeRect(20,20,216,984);g.strokeRect(20,20,216,984);
 const L=[...word],s=Math.min(190,900/L.length*.95);g.font=`900 ${s}px "Noto Sans CJK JP"`;g.textAlign='center';g.textBaseline='middle';L.forEach((ch,i)=>{const y=60+904*(i+.5)/L.length;g.fillStyle=tone;g.fillText(ch,128,y);g.fillStyle='#fff';g.globalAlpha=.85;g.shadowBlur=10;g.fillText(ch,128,y);g.globalAlpha=1;g.shadowBlur=30});tex[name]=c}
tall('n0','アシャ','#ff2d95','#1c0616');tall('n1','OCEAN','#19d9ff','#04141c');tall('n2','酒場','#ff7a2a','#1c0c04');tall('n3','ホテル','#a64dff','#10061c');tall('n4','釣人','#2dffb0','#04180f');tall('n5','電脳街','#ffd23f','#1a1404');tall('n6','24H','#ff3b3b','#1c0505');
function wide(name,word,tone,back){const [c,g]=cv(1024,256);g.fillStyle=back;g.fillRect(0,0,1024,256);for(let i=0;i<40;i++){g.fillStyle='rgba(255,255,255,.03)';g.fillRect(0,i*7,1024,2)}g.shadowColor=tone;g.shadowBlur=44;g.strokeStyle=tone;g.lineWidth=10;g.strokeRect(18,18,988,220);g.font=`900 ${word.length>12?84:128}px "Noto Sans CJK JP"`;g.textAlign='center';g.textBaseline='middle';g.fillStyle=tone;g.fillText(word,512,134);g.fillStyle='#fff';g.shadowBlur=12;g.globalAlpha=.9;g.fillText(word,512,134);tex[name]=c}
wide('w0','ASHA 朝','#ff2d95','#16040f');wide('w1','BUILD YOUR OCEAN','#19d9ff','#03111a');wide('w2','夜の海','#a64dff','#0d0418');
{const [c,g]=cv(1024,1024);g.fillStyle='#15141d';g.fillRect(0,0,1024,1024);for(let i=0;i<26000;i++){const v=rr(10,46);g.fillStyle=`rgba(${v},${v},${v+8},.5)`;g.fillRect(R()*1024,R()*1024,2,2)}for(let i=0;i<9;i++){g.fillStyle='rgba(6,6,11,.5)';g.beginPath();g.ellipse(R()*1024,R()*1024,rr(60,190),rr(30,90),R()*3,0,7);g.fill()}g.strokeStyle='rgba(0,0,0,.6)';g.lineWidth=3;for(let i=0;i<6;i++){g.beginPath();let x=R()*1024,y=R()*1024;g.moveTo(x,y);for(let k=0;k<7;k++){x+=rr(-60,60);y+=rr(10,60);g.lineTo(x,y)}g.stroke()}tex.road=c}
{const [c,g]=cv(256,256);const G=g.createRadialGradient(128,128,0,128,128,128);G.addColorStop(0,'rgba(255,255,255,.85)');G.addColorStop(.25,'rgba(255,255,255,.32)');G.addColorStop(.6,'rgba(255,255,255,.07)');G.addColorStop(1,'rgba(255,255,255,0)');g.fillStyle=G;g.fillRect(0,0,256,256);tex.halo=c}
{const [c,g]=cv(16,1024);const G=g.createLinearGradient(0,0,0,1024);G.addColorStop(0,'#05040f');G.addColorStop(.3,'#120a2c');G.addColorStop(.46,'#3a1050');G.addColorStop(.52,'#6a1a66');G.addColorStop(1,'#6a1a66');g.fillStyle=G;g.fillRect(0,0,16,1024);tex.sky=c}
// The street, block by block. One list, for this picture and for the app.
const TONE={n0:'#ff2d95',n1:'#19d9ff',n2:'#ff7a2a',n3:'#a64dff',n4:'#2dffb0',n5:'#ffd23f',n6:'#ff3b3b'};
const D=9,N=14,blocks=[];const f2=v=>+v.toFixed(3);
for(let b=0;b<N;b++){const it=[];const box=(t,p,s,o={})=>it.push({k:'box',t,p:p.map(f2),s:s.map(f2),...o});
 for(const side of [-1,1]){const h=rr(12,30)+(R()<.2?14:0),w=9,x=side*(5.6+rr(0,.9)+w/2),f=pick(['f0','f1','f2','f3']),d=D-rr(0,.8),fl=9.5;
  box(f,[x,h/2+3.4,0],[w,h,d],{u:[w/fl,h/fl],v:[d/fl,h/fl],o:[f2(R()),0]});
  const sh=pick(['s0','s1','s2','s3']);box(sh,[x-side*.25,1.7,0],[w,3.4,d*.96],{u:[1,1],v:[1,1],g:.8});
  box('#1d1a28',[x-side*.45,3.45,0],[w,.22,d]);box('#14121c',[x,h+3.6,0],[w+.4,.5,d+.3]);
  box('#0e0d14',[x+rr(-2,2),h+4.6,rr(-2,2)],[rr(1.5,3),1.8,rr(1.5,3)]);
  if(R()<.6){const ax=x+rr(-3,3);box('#0b0b10',[ax,h+7,0],[.08,6,.08]);it.push({k:'blink',p:[f2(ax),f2(h+10),0],c:'#ff2a2a',r:1.6})}
  const cnt=1+(R()<.55?1:0);for(let i=0;i<cnt;i++){const n=pick(Object.keys(TONE)),sw=rr(.9,1.25),shh=sw*rr(3.2,4),sx=side*(4.55+rr(0,.25)),y=rr(5,8)+i*5.2,z=rr(-3.2,3.2);
   box(n,[sx,y,z],[sw,shh,.22],{u:[1,1],v:[.1,1],g:1.3,e:'#101014'});box('#16151e',[sx+side*.8,y+shh*.4,z],[1.2,.08,.08]);box('#16151e',[sx+side*.8,y-shh*.4,z],[1.2,.08,.08]);
   it.push({k:'halo',p:[f2(sx),f2(y),f2(z+.3)],c:TONE[n],r:f2(shh*.8),a:.2})}
  for(let i=0;i<3;i++)if(R()<.7)box('#272834',[side*(5.45),rr(5,h),rr(-3.5,3.5)],[.7,.6,1]);
  box('#101018',[side*5.2,rr(8,16),0],[.12,.12,D]);
  if(b%2==0){box('#1a1a24',[side*4.3,2.6,-3],[.09,5.2,.09]);box('#1a1a24',[side*3.9,5.2,-3],[.9,.07,.07]);box('#fff0d8',[side*3.5,5.13,-3],[.55,.06,.16],{g:2.2});it.push({k:'halo',p:[side*3.5,5.1,-2.9],c:'#ffd9a8',r:1.3,a:.35})}
  if(R()<.5)box(pick(['v0','v1']),[side*4.85,1.05,rr(-2,3)],[.8,1.9,1.05],{u:[1,1],v:[1,1],g:.85});
  box('#1c1b26',[side*4.7,.07,0],[1.9,.14,D]);}
 if(b%5==2){const w=pick(['w0','w1','w2']);box('#12121a',[0,9.4,0],[11.6,.25,.5]);box(w,[0,10.9,0],[8.4,2.1,.25],{u:[1,1],v:[.1,1],g:1.25,e:'#101014'});it.push({k:'halo',p:[0,10.9,.4],c:w=='w1'?'#19d9ff':w=='w0'?'#ff2d95':'#a64dff',r:3.6,a:.16})}
 if(b%3==1)for(let i=0;i<3;i++)box('#07070b',[0,rr(9,14),rr(-4,4)],[11.5,.035,.035]);
 for(const z of [-3,1.5])box('#b8b4a8',[0,.012,z],[.14,.01,2],{g:.55});
 blocks.push(it)}
// The cars are one real model (worlds/car.bin) in different paint: colour, how metallic, how rough.
const cars=[['#8f98ab',.8,.28],['#b3081c',.55,.24],['#0c0d14',.6,.2],['#f0a800',.35,.26],['#0b3fa8',.7,.24],['#d9dce6',.3,.3],['#4b0f7a',.75,.22],['#e2571c',.45,.26]];
{const [c,g]=cv(1024,512);let G=g.createLinearGradient(0,0,0,512);G.addColorStop(0,'#070512');G.addColorStop(.42,'#1c0c30');G.addColorStop(.5,'#5a1a62');G.addColorStop(.52,'#1a0c20');G.addColorStop(1,'#08070d');g.fillStyle=G;g.fillRect(0,0,1024,512);
 g.shadowBlur=16;for(let i=0;i<46;i++){const x=R()*1024,near=Math.abs(Math.sin(x/1024*6.28318)),h=rr(16,70)*(.4+near),y=256-rr(8,120)*(.35+near);g.fillStyle=g.shadowColor=pick(['#ff2d95','#19d9ff','#ffb03a','#a64dff','#2dffb0','#ff7a2a','#fff0d0']);g.fillRect(x,y-h/2,rr(6,18),h)}
 for(let i=0;i<14;i++){g.fillStyle=g.shadowColor=pick(['#ffb35a','#5fd8ff','#ff70b8']);g.fillRect(R()*1024,232,rr(40,90),26)}g.shadowBlur=0;for(let i=0;i<260;i++){g.fillStyle=pick(['#ffd9a0','#cfeaff','#ffb0dd']);g.globalAlpha=.7;g.fillRect(R()*1024,rr(70,225),4,5)}g.globalAlpha=1;tex.env_street=c}
{const [c,g]=cv(1024,512);let G=g.createLinearGradient(0,0,0,256);[[0,'#3a2768'],[.5,'#a34a80'],[.8,'#ff8a5c'],[1,'#ffd08a']].forEach(q=>G.addColorStop(...q));g.fillStyle=G;g.fillRect(0,0,1024,258);g.fillStyle='#4a2f48';g.fillRect(0,256,1024,256);G=g.createRadialGradient(560,222,6,560,222,210);G.addColorStop(0,'#fffbe0');G.addColorStop(.14,'#ffe09a');G.addColorStop(1,'rgba(255,150,90,0)');g.fillStyle=G;g.fillRect(0,0,1024,256);tex.env_dusk=c}
const L=h=>{const c=new T.Color(h);return [c.r,c.g,c.b]};
const layouts={street:{depth:D,repeat:N,blocks,cars,set:{fog:['#4a1258',10,96],sky:'sky',height:2,pace:2.6,floor:{t:'road',scale:.16,mirror:.42},bloom:[.45,.3,.75],rain:1,lanes:[1.95,-1.95],sway:.05,env:['env_street',2.2]}}};
// A shape of its own: corners with a place in the picture and the light that falls there.
function mesh(t,light){const o=[];const n3=(a,b,c)=>{const u=[b[0]-a[0],b[1]-a[1],b[2]-a[2]],v=[c[0]-a[0],c[1]-a[1],c[2]-a[2]],n=[u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0]],l=Math.hypot(...n)||1;return n.map(q=>q/l)};
 const put=(p,uv,n,col,al)=>{const k=light?light(p,n):[1,1,1];o.push(...p.map(q=>+q.toFixed(2)),+uv[0].toFixed(2),+uv[1].toFixed(2),...[0,1,2].map(i=>+(col[i]*k[i]).toFixed(3)),al)};
 return {o,t,quad(a,b,c,d,ua,ub,uc,ud,col=[1,1,1],al=1,nn){const n=nn||n3(a,b,c);put(a,ua,nn?nn:n,col,al);put(b,ub,n,col,al);put(c,uc,n,col,al);put(a,ua,n,col,al);put(c,uc,n,col,al);put(d,ud,n,col,al)},
  grid(f,nu,nv,uv,col,al){for(let i=0;i<nu;i++)for(let j=0;j<nv;j++){const q=(x,y)=>[f(x/nu,y/nv),uv(x/nu,y/nv)],[a,ua]=q(i,j),[b,ub]=q(i+1,j),[c,uc]=q(i+1,j+1),[d,ud]=q(i,j+1);this.quad(a,b,c,d,ua,ub,uc,ud,col,al)}},
  item(){return {k:'mesh',t,tris:o}}}}
// ---------- the hall
{const [c,g]=cv(1024,1024);g.fillStyle='#4a443f';g.fillRect(0,0,1024,1024);for(let y=0;y<8;y++)for(let x=-1;x<5;x++){const X=x*256+(y%2)*128,Y=y*128,v=rr(118,168);g.fillStyle=`rgb(${v},${v*.94},${v*.87})`;g.beginPath();g.roundRect(X+5,Y+5,246,118,9);g.fill();const G=g.createLinearGradient(0,Y,0,Y+128);G.addColorStop(0,'rgba(255,255,255,.16)');G.addColorStop(.15,'rgba(255,255,255,0)');G.addColorStop(1,'rgba(0,0,0,.3)');g.fillStyle=G;g.fillRect(X+5,Y+5,246,118)}
 for(let i=0;i<16000;i++){const v=R()<.5?0:255;g.fillStyle=`rgba(${v},${v},${v},${R()*.10})`;g.fillRect(R()*1024,R()*1024,rr(1,6),rr(1,5))}grime(g,1024,1024,60,.35);tex.stone=c}
{const [c,g]=cv(1024,1024);g.fillStyle='#2a2624';g.fillRect(0,0,1024,1024);for(let y=0;y<4;y++)for(let x=0;x<4;x++){const v=((x+y)%2?rr(118,140):rr(80,100));g.fillStyle=`rgb(${v},${v*.95},${v*.9})`;g.fillRect(x*256+4,y*256+4,248,248);for(let i=0;i<5;i++){g.strokeStyle=`rgba(255,255,255,${R()*.12})`;g.lineWidth=rr(1,4);g.beginPath();let X=x*256+R()*250,Y=y*256+R()*250;g.moveTo(X,Y);for(let k=0;k<4;k++){X=Math.min(x*256+250,Math.max(x*256+5,X+rr(-60,60)));Y=Math.min(y*256+250,Math.max(y*256+5,Y+rr(-60,60)));g.lineTo(X,Y)}g.stroke()}}tex.tiles=c}
{const [c,g]=cv(512,1024);g.fillStyle='#7d0f1c';g.fillRect(0,0,512,1024);for(let i=0;i<512;i+=4){g.fillStyle=`rgba(0,0,0,${.05+.13*Math.abs(Math.sin(i*.024))})`;g.fillRect(i,0,4,1024)}g.strokeStyle='#e0a83a';g.lineWidth=22;g.strokeRect(34,-40,444,1030);g.lineWidth=5;g.strokeRect(62,-40,388,1002);
 g.save();g.translate(256,470);g.fillStyle='#e0a83a';g.beginPath();g.ellipse(-12,0,140,74,0,0,7);g.fill();g.beginPath();g.moveTo(104,0);g.lineTo(190,-80);g.lineTo(166,0);g.lineTo(190,80);g.fill();g.fillStyle='#7d0f1c';g.beginPath();g.arc(-88,-16,13,0,7);g.fill();g.lineWidth=8;g.strokeStyle='#7d0f1c';for(let i=0;i<3;i++){g.beginPath();g.arc(-60+i*46,0,48,-.9,.9);g.stroke()}g.restore();
 g.fillStyle='#e0a83a';g.beginPath();[[150,300],[180,220],[218,280],[256,200],[294,280],[332,220],[362,300]].forEach((p,i)=>i?g.lineTo(...p):g.moveTo(...p));g.fill();tex.banner=c}
{const [c,g]=cv(512,1024);g.fillStyle='#08080e';g.fillRect(0,0,512,1024);g.save();g.beginPath();g.moveTo(40,1000);g.lineTo(40,330);g.quadraticCurveTo(50,110,256,20);g.quadraticCurveTo(462,110,472,330);g.lineTo(472,1000);g.clip();for(let y=0;y<14;y++)for(let x=0;x<6;x++){g.fillStyle=`hsl(${pick([205,215,225,190,265,40])},${rr(50,85)}%,${rr(32,64)}%)`;g.beginPath();const X=x*86-10+(y%2)*43,Y=y*78;g.moveTo(X+43,Y-40);g.lineTo(X+86,Y+38);g.lineTo(X+43,Y+118);g.lineTo(X,Y+38);g.fill();g.strokeStyle='#07070c';g.lineWidth=7;g.stroke()}g.restore();g.fillStyle='#08080e';g.fillRect(246,20,20,1000);g.fillRect(40,520,432,16);tex.glass=c}
{const [c,g]=cv(128,256);for(const [w,h,col,a] of [[50,210,'255,90,10',.5],[36,170,'255,150,30',.8],[20,110,'255,235,160',1]]){const G=g.createRadialGradient(64,200,4,64,200-h*.35,h*.75);G.addColorStop(0,`rgba(${col},${a})`);G.addColorStop(1,`rgba(${col},0)`);g.fillStyle=G;g.beginPath();g.moveTo(64,240-h);g.bezierCurveTo(64+w*1.1,240-h*.45,64+w,238,64,240);g.bezierCurveTo(64-w,238,64-w*1.1,240-h*.45,64,240-h);g.fill()}tex.flame=c}
{const [c,g]=cv(16,1024);g.fillStyle='#0a0a12';g.fillRect(0,0,16,1024);tex.dark=c}
const HD=6;
const torchlight=(p,n)=>{let r=.008,g=.012,b=.03;for(let k=-3;k<=3;k++){for(const s of [-1,1]){const d=[s*2.55-p[0],2.75-p[1],k*HD-p[2]],q=d[0]*d[0]+d[1]*d[1]+d[2]*d[2],l=Math.sqrt(q)||1,f=(Math.max(0,(d[0]*n[0]+d[1]*n[1]+d[2]*n[2])/l)*.85+.15)/(1+q*.95);r+=2.5*f;g+=1.0*f;b+=.27*f}
  for(const s of [-1,1]){const d=[s*5-p[0],3.8-p[1],k*HD+3-p[2]],q=d[0]*d[0]+d[1]*d[1]+d[2]*d[2],l=Math.sqrt(q)||1,f=(Math.max(0,(d[0]*n[0]+d[1]*n[1]+d[2]*n[2])/l)*.8+.2)/(1+q*.3);r+=.05*f;g+=.17*f;b+=.46*f}}return [r,g,b]};
{const st=mesh('stone',torchlight),fl=mesh('tiles',torchlight),cp=mesh('plain',torchlight),bn=mesh('banner',(p,n)=>torchlight(p,n).map(v=>v*1.3)),items=[];
 for(const s of [-1,1]){
  // aisle wall and ceiling
  st.grid((u,v)=>[s*5.6,v*7,s>0?-3+u*6:3-u*6],8,8,(u,v)=>[u*2.4,-v*2.8]);
  st.grid((u,v)=>[s*(5.6-u*2),7,s>0?-3+v*6:3-v*6],2,6,(u,v)=>[u*.8,v*2.4]);
  // columns
  const cx=s*3.4,seg=20,prof=[[.62,0],[.62,.34],[.5,.42],[.44,.6],[.42,3.7],[.5,3.86],[.66,4.0],[.66,4.35]];
  for(let j=0;j+1<prof.length;j++){const m=j==3?7:1;for(let q=0;q<m;q++)for(let i=0;i<seg;i++){const y0=prof[j][1]+(prof[j+1][1]-prof[j][1])*q/m,y1=prof[j][1]+(prof[j+1][1]-prof[j][1])*(q+1)/m,r0=prof[j][0],r1=prof[j+1][0],fl2=k=>j==3?1-.06*(k%2):1,P=(k,rad,y)=>{const a=k/seg*6.28318;return [cx+Math.sin(a)*rad*fl2(k),y,Math.cos(a)*rad*fl2(k)]};
    st.quad(P(i,r0,y0),P(i+1,r0,y0),P(i+1,r1,y1),P(i,r1,y1),[i/seg*1.6,-y0*.4],[(i+1)/seg*1.6,-y0*.4],[(i+1)/seg*1.6,-y1*.4],[i/seg*1.6,-y1*.4])}}
  // arches along the nave, a half on each side of the column, and the wall above them
  const ry=4.35,rad=2.42,top=6.6;
  for(const e of [-1,1]){const arc=u=>{const a=u*Math.PI/2;return [e*(3-Math.cos(a)*rad),ry+Math.sin(a)*rad]};
   for(const [x,face] of [[s*3.05,-s],[s*3.75,s]]){const n=10;for(let i=0;i<n;i++){const A=arc(i/n),B=arc((i+1)/n);for(let q=0;q<3;q++){const y=(P,k)=>P[1]+(top+.6-P[1])*k/3,a=[x,y(A,q),A[0]],b=[x,y(B,q),B[0]],c=[x,y(B,q+1),B[0]],d=[x,y(A,q+1),A[0]],uv=p=>[p[2]*.4,-p[1]*.4];const flip=(face>0)==(e>0);flip?st.quad(b,a,d,c,uv(b),uv(a),uv(d),uv(c),[1,1,1],1,[face,0,0]):st.quad(a,b,c,d,uv(a),uv(b),uv(c),uv(d),[1,1,1],1,[face,0,0])}}
     const Z0=arc(0)[0];const a=[x,ry,0],b=[x,ry,Z0],c=[x,top+.6,Z0],d=[x,top+.6,0],uv=p=>[p[2]*.4,-p[1]*.4];const flip=(face>0)==(e>0);flip?st.quad(b,a,d,c,uv(b),uv(a),uv(d),uv(c),[1,1,1],1,[face,0,0]):st.quad(a,b,c,d,uv(a),uv(b),uv(c),uv(d),[1,1,1],1,[face,0,0])}
   const n=12;for(let i=0;i<n;i++){const A=arc(i/n),B=arc((i+1)/n),an=(i+.5)/n*Math.PI/2,nn=[0,-Math.sin(an),e*Math.cos(an)];const a=[s*3.05,A[1],A[0]],b=[s*3.75,A[1],A[0]],c=[s*3.75,B[1],B[0]],d=[s*3.05,B[1],B[0]];st.quad(a,b,c,d,[0,i*.12],[.3,i*.12],[.3,i*.12+.12],[0,i*.12+.12],[1.12,1.1,1.05],1,nn)}}
  // the window and the banner between the columns
  items.push({k:'mesh',t:'glass',tris:(()=>{const m=mesh('glass');const X=s*5.55,a=[X,1.7,s>0?2.05:3.95],b=[X,1.7,s>0?3.95:2.05],c=[X,5.6,b[2]],d=[X,5.6,a[2]];m.quad(a,b,c,d,[0,1],[1,1],[1,0],[0,0],[.75,.75,.8]);return m.o})()});
  {const X=s*2.98,n=6;for(let i=0;i<n;i++)for(let j=0;j<4;j++){const w=(q)=>.05*Math.sin(q*4),P=(q,k)=>[X-s*w(q),6.95-2.55*q-(q==1?.0:0)+(q==1?-.32*(1-Math.abs(k-.5)*2):0),(s>0?-1:1)*(k-.5)*1.25+3];const a=P((i+1)/n,j/4),b=P((i+1)/n,(j+1)/4),c=P(i/n,(j+1)/4),d=P(i/n,j/4),U=(q,k)=>[k,q];bn.quad(a,b,c,d,U((i+1)/n,j/4),U((i+1)/n,(j+1)/4),U(i/n,(j+1)/4),U(i/n,j/4),[1,1,1],1,[-s,0,0])}}
  // torch
  const bx=(p,z,c,g)=>items.push({k:'box',t:c,p:p.map(f2),s:z,g});bx([s*2.86,2.12,0],[.34,.06,.08],'#15110e');bx([s*2.68,2.3,0],[.09,.5,.09],'#2a1a10');bx([s*2.68,2.56,0],[.2,.1,.2],'#1a1512');
  for(const w of [0,1]){const m=mesh('flame'),W=.26,h=.95,X=s*2.68;w?m.quad([X,2.52,W],[X,2.52,-W],[X,2.52+h,-W],[X,2.52+h,W],[0,1],[1,1],[1,0],[0,0],[1.6,1.6,1.6]):m.quad([X-W,2.52,0],[X+W,2.52,0],[X+W,2.52+h,0],[X-W,2.52+h,0],[0,1],[1,1],[1,0],[0,0],[1.6,1.6,1.6]);items.push(m.item())}
  items.push({k:'halo',p:[s*2.62,2.85,.12],c:'#ff8a30',r:1.7,a:.42});}
 // the vault, and a rib over every pair of columns
 st.grid((u,v)=>{const a=(1-u)*Math.PI;return [Math.cos(a)*3.06*-1*-1,6.55+Math.sin(a)*2.5,3-v*6]},18,6,(u,v)=>[u*3.2,v*2.4]);
 {const n=20,R1=3.06,R0=2.62;for(let i=0;i<n;i++){const P=(k,r,z)=>{const a=Math.PI*(1-k/n);return [Math.cos(a)*r,6.2+Math.sin(a)*(r*.82),z]};const t=k=>k/n*3;st.quad(P(i,R0,.3),P(i+1,R0,.3),P(i+1,R1,.3),P(i,R1,.3),[t(i),.2],[t(i+1),.2],[t(i+1),0],[t(i),0],[1.15,1.12,1.05],1,[0,0,1]);st.quad(P(i,R0,-.3),P(i+1,R0,-.3),P(i+1,R0,.3),P(i,R0,.3),[t(i),.2],[t(i+1),.2],[t(i+1),0],[t(i),0],[1.1,1.07,1])}
  for(const s of [-1,1]){st.quad([s>0?2.62:-3.06,4.3,.3],[s>0?3.06:-2.62,4.3,.3],[s>0?3.06:-2.62,6.25,.3],[s>0?2.62:-3.06,6.25,.3],[0,1],[.2,1],[.2,.2],[0,.2],[1.1,1.07,1],1,[0,0,1]);const a=[s*2.62,4.3,s>0?-.3:.3],b=[s*2.62,4.3,s>0?.3:-.3];st.quad(a,b,[b[0],6.25,b[2]],[a[0],6.25,a[2]],[0,1],[.25,1],[.25,.2],[0,.2],[1.1,1.07,1],1,[-s,0,0]);st.quad([s>0?2.62:-3.3,4.32,-.3],[s>0?3.3:-2.62,4.32,-.3],[s>0?3.3:-2.62,4.32,.3],[s>0?2.62:-3.3,4.32,.3],[0,0],[.2,0],[.2,.2],[0,.2],[1,1,1],1,[0,-1,0])}}
 fl.grid((u,v)=>[-5.6+u*11.2,.0,3-v*6],16,12,(u,v)=>[u*11.2/4,v*1.5],[1,1,1],.8);
 for(const [a,b,c] of [[-1.15,-1,'#a81220'],[-1,-.92,'#d9a03a'],[-.92,.92,'#8e0d18'],[.92,1,'#d9a03a'],[1,1.15,'#a81220']])cp.grid((u,v)=>[a+u*(b-a),.03,3-v*6],b-a>1?6:1,12,()=>[0,0],L(c).map(q=>q*1.7),1);
 items.push(st.item(),fl.item(),cp.item(),bn.item());
 layouts.hall={depth:HD,repeat:13,blocks:[items],cars:[],set:{fog:['#0d0a10',10,62],sky:'dark',height:1.75,pace:1.25,floor:{t:'dark',scale:1,mirror:.7},bloom:[.55,.35,.7],embers:1,sway:.09}}}
// ---------- the road by the sea
{const [c,g]=cv(1600,1000);const H=548,G=g.createLinearGradient(0,0,0,H);[[0,'#2a1a52'],[.3,'#6a2f7c'],[.58,'#c4517c'],[.8,'#ff8a5c'],[.94,'#ffc06a'],[1,'#ffd98a']].forEach(q=>G.addColorStop(...q));g.fillStyle=G;g.fillRect(0,0,1600,H+2);
 const X=1010,Y=430;let S=g.createRadialGradient(X,Y,40,X,Y,620);S.addColorStop(0,'rgba(255,240,190,.85)');S.addColorStop(.25,'rgba(255,190,110,.4)');S.addColorStop(1,'rgba(255,140,90,0)');g.fillStyle=S;g.fillRect(0,0,1600,H);
 g.filter='blur(7px)';for(let i=0;i<95;i++){const y=Math.pow(R(),1.3)*430+30,w=rr(80,420)*(1-y/900),x=rr(-100,1700);g.fillStyle=y>280?`rgba(255,${rr(130,190)},${rr(110,140)},${rr(.10,.32)})`:`rgba(${rr(110,190)},${rr(60,90)},${rr(120,150)},${rr(.08,.28)})`;g.beginPath();g.ellipse(x,y,w,rr(4,15),rr(-.05,.02),0,7);g.fill()}g.filter='none';
 S=g.createLinearGradient(0,Y-105,0,Y+105);S.addColorStop(0,'#fff6cf');S.addColorStop(1,'#ffb347');g.fillStyle=S;g.beginPath();g.arc(X,Y,96,0,7);g.fill();g.filter='blur(3px)';for(let i=0;i<4;i++){g.fillStyle='rgba(255,150,100,.55)';g.beginPath();g.ellipse(X+rr(-60,60),Y+20+i*20,rr(60,140),4+i,0,0,7);g.fill()}g.filter='none';
 for(const [col,base,amp,sd,from,to] of [['#9a4270',70,58,1.3,0,900],['#5c2552',36,40,4.1,0,640]]){g.fillStyle=col;g.beginPath();g.moveTo(from,H+4);for(let x=from;x<=to;x+=6){const k=Math.sin((x-from)/(to-from)*Math.PI*.5+Math.PI/2);g.lineTo(x,H+2-Math.max(0,(base+amp*(Math.sin(x*.006*sd)+.5*Math.sin(x*.017+sd)+.22*Math.sin(x*.05*sd)))*k))}g.lineTo(to,H+4);g.fill()}
 g.fillStyle='#ffcf8a';g.fillRect(0,H,1600,452);tex.dusk=c}
{const [c,g]=cv(1024,1024);g.fillStyle='#4a3658';g.fillRect(0,0,1024,1024);for(let i=0;i<2600;i++){const y=R()*1024;g.fillStyle=R()<.5?`rgba(255,180,130,${rr(.05,.22)})`:`rgba(60,30,70,${rr(.05,.25)})`;g.beginPath();g.ellipse(R()*1024,y,rr(12,70),rr(1.5,5),0,0,7);g.fill()}tex.water=c}
{const [c,g]=cv(512,512);g.fillStyle='#fff';g.fillRect(0,0,512,512);for(let i=0;i<9000;i++){const v=rr(120,255);g.fillStyle=`rgba(${v},${v},${v},.5)`;g.fillRect(R()*512,R()*512,2,3)}tex.grain=c}
const sun=(p,n)=>{const d=.30*Math.max(0,n[2]*-.0+n[0]*.35-n[2]*.75)+.12*Math.max(0,n[1]);return [.30+1.5*d,.20+.9*d,.27+.62*d]};
{const RD=24,mk=(seedShift)=>{const it=[],ro=mesh('grain',null),gr=mesh('grain',sun),pl=mesh('plain',sun),q=(m,x0,x1,z0,z1,y,col,al=1,su=.5)=>m.quad([x0,y,z1],[x1,y,z1],[x1,y,z0],[x0,y,z0],[x0*su,z1*su],[x1*su,z1*su],[x1*su,z0*su],[x0*su,z0*su],col,al,[0,1,0]);
 q(ro,-5.2,4.6,-RD/2,RD/2,.0,L('#54394f'),.86);for(const x of [-4.4,4.0])q(ro,x-.07,x+.07,-RD/2,RD/2,.012,L('#e8c8b0'));for(let z=-RD/2+1;z<RD/2;z+=6)q(ro,-.27,-.13,z,z+2.8,.012,L('#ecd0b0'));
 // land on the left, rising to the hills
 for(let i=0;i<7;i++)for(let j=0;j<8;j++){const h=(a,b)=>a==0?.04:Math.pow(a/7,1.5)*3.4+.35*Math.sin(b*Math.PI/4+a*1.7)*Math.min(1,a/3),P=(a,b)=>[-5.2-a*4.5,h(a,b),RD/2-b*RD/8];gr.quad(P(i+1,j),P(i,j),P(i,j+1),P(i+1,j+1),[i+1,j],[i,j],[i,j+1],[i+1,j+1],L(pick(['#8a5058','#93585c','#7d4854'])))}
 // the wall over the sea
 const bx=(p,s,c,o={})=>it.push({k:'box',t:c,p:p.map(f2),s:s.map(f2),...o});
 bx([4.95,.32,0],[.36,.64,RD],'#8a5a66');bx([4.95,.67,0],[.5,.09,RD],'#d08a74');for(let z=-10;z<=10;z+=4)bx([4.95,.36,z],[.42,.72,.42],'#a06a6c');
 // lamps
 for(const z of [-6,6]){bx([5,2.9,z],[.09,4.5,.09],'#3a2038');bx([4.45,5.1,z],[1.15,.07,.07],'#3a2038');bx([4,5.03,z],[.5,.07,.18],'#ffe0a8',{g:2});it.push({k:'halo',p:[4,5,z+.1],c:'#ffc070',r:1.2,a:.4})}
 // palms
 const palm=(x,z,h,lean)=>{const n=9,C=k=>[x+lean*Math.pow(k,1.8),h*k,z],W=k=>.20-.10*k;for(let i=0;i<n;i++){const a=C(i/n),b=C((i+1)/n);for(let s=0;s<6;s++){const p=(c,k,r)=>{const an=k/6*6.28318;return [c[0]+Math.sin(an)*r,c[1],c[2]+Math.cos(an)*r]};pl.quad(p(a,s,W(i/n)*1.15),p(a,s+1,W(i/n)*1.15),p(b,s+1,W((i+1)/n)),p(b,s,W((i+1)/n)),[0,0],[0,0],[0,0],[0,0],L('#7a4a4e'))}}
  const top=C(1);for(let f=0;f<13;f++){const an=f/13*6.28318+R()*.3,len=rr(2,2.7),dr=rr(.5,1.15),S=8,P=k=>[top[0]+Math.sin(an)*len*k,top[1]+.75*Math.sin(k*2.2)*.9-dr*k*k*1.7,top[2]+Math.cos(an)*len*k],sd=[Math.cos(an),0,-Math.sin(an)];for(let i=0;i<S;i++){const a=P(i/S),b=P((i+1)/S),w=k=>.44*Math.sin(Math.min(1,k*1.05+.08)*Math.PI)+.03,o=(c,k,m)=>[c[0]+sd[0]*w(k)*m,c[1]-Math.abs(m)*w(k)*.55,c[2]+sd[2]*w(k)*m];for(const m of [-1,1]){const col=L(i%2?'#4d5a48':'#3c4a44');pl.quad(a,o(a,i/S,m),o(b,(i+.35)/S,m*1.0),b,[0,0],[0,0],[0,0],[0,0],col,1,[sd[0]*m*.5,.8,.2])}}}};
 palm(-6.4,rr(-9,-6),rr(5.5,7),rr(.4,1));palm(-6.9,rr(1,4),rr(6,7.6),rr(-.2,.9));if(R()<.6)palm(-9.5,rr(6,10),rr(5,6),rr(-.6,.6));
 // little houses on the slope
 if(R()<.8){const x=rr(-17,-13),z=rr(-6,6),y=1.4,w=rr(3,4.6),h=rr(2.4,3.6);bx([x,y+h/2,z],[w,h,4],pick(['#b87a6e','#a8687a','#c08a72']));bx([x,y+h+.1,z],[w+.5,.22,4.5],'#6e3444');for(let i=0;i<3;i++)bx([x+w/2+.02,y+h*.55,z-1.3+i*1.3],[.05,.8,.6],'#ffd890',{g:1.5})}
 it.push(ro.item(),gr.item(),pl.item());return it};
 const B=[];for(let i=0;i<6;i++)B.push(mk(i));
 {const it=B[2];it.push({k:'box',t:'#4a3a48',p:[-5.7,1.5,2],s:[.1,3,.1]});it.push({k:'box',t:'sign',e:'#2a3040',p:[-5.7,3.1,2],s:[2.3,1.15,.08],u:[1,1],v:[1,1]})}
 {const [c,g]=cv(1024,512);g.fillStyle='#1d5a86';g.fillRect(0,0,1024,512);g.strokeStyle='#f4ead8';g.lineWidth=16;g.strokeRect(24,24,976,464);g.fillStyle='#f4ead8';g.font='800 150px "Noto Sans CJK JP"';g.fillText('OCEAN',80,220);g.fillText('HOME',80,410);g.textAlign='right';g.fillText('12',940,220);g.fillText('∞',940,410);tex.sign=c}
 layouts.drive={depth:RD,repeat:6,blocks:B,cars,set:{fog:['#e07f68',30,170],sky:'dusk',fill:1,height:1.75,pace:6.5,floor:{t:'water',scale:.05,mirror:.42,tint:.28},bloom:[.32,.2,.9],lanes:[1.9,-2.3],sway:0,env:['env_dusk',1.5]}}}
// ---------- the basement
{const [c,g]=cv(1024,1024);g.fillStyle='#8d8c80';g.fillRect(0,0,1024,1024);g.filter='blur(26px)';for(let i=0;i<70;i++){const d=R()<.55;g.fillStyle=d?`rgba(38,42,34,${rr(.12,.4)})`:`rgba(196,192,168,${rr(.08,.25)})`;g.beginPath();g.ellipse(R()*1024,R()*1024,rr(40,190),rr(30,130),R()*3,0,7);g.fill()}g.filter='none';
 for(let i=0;i<22000;i++){const v=R()<.6?20:215;g.fillStyle=`rgba(${v},${v},${v-8},${R()*.12})`;g.fillRect(R()*1024,R()*1024,rr(1,5),rr(1,5))}
 g.strokeStyle='rgba(18,20,16,.55)';for(const y of [340,682,1022]){g.lineWidth=5;g.beginPath();g.moveTo(0,y);g.lineTo(1024,y);g.stroke()}for(const x of [2,512]){g.lineWidth=4;g.beginPath();g.moveTo(x,0);g.lineTo(x,1024);g.stroke()}
 for(let y=90;y<1024;y+=171)for(const x of [130,390,640,900]){g.fillStyle='rgba(14,15,12,.75)';g.beginPath();g.arc(x,y,9,0,7);g.fill()}
 for(let i=0;i<26;i++){const x=R()*1024,l=rr(140,620),w=rr(5,34),G=g.createLinearGradient(0,0,0,l),rust=R()<.4;G.addColorStop(0,rust?'rgba(104,52,20,.55)':'rgba(16,20,15,.6)');G.addColorStop(1,'rgba(20,20,15,0)');g.fillStyle=G;g.fillRect(x,0,w,l)}
 g.strokeStyle='rgba(10,10,8,.7)';for(let i=0;i<8;i++){g.lineWidth=rr(1,3);g.beginPath();let x=R()*1024,y=R()*1024;g.moveTo(x,y);for(let k=0;k<11;k++){x+=rr(-34,34);y+=rr(8,48);g.lineTo(x,y)}g.stroke()}tex.concrete=c}
{const [c,g]=cv(1024,1024);g.fillStyle='#6d6c62';g.fillRect(0,0,1024,1024);g.filter='blur(18px)';for(let i=0;i<60;i++){g.fillStyle=R()<.6?`rgba(16,18,14,${rr(.2,.55)})`:`rgba(150,146,126,${rr(.08,.2)})`;g.beginPath();g.ellipse(R()*1024,R()*1024,rr(40,210),rr(30,150),R()*3,0,7);g.fill()}g.filter='none';for(let i=0;i<20000;i++){const v=R()<.6?10:190;g.fillStyle=`rgba(${v},${v},${v},${R()*.13})`;g.fillRect(R()*1024,R()*1024,rr(1,5),rr(1,4))}g.strokeStyle='rgba(205,180,60,.42)';g.lineWidth=9;g.setLineDash([60,8,95,12]);g.beginPath();g.arc(512,512,205,0,7);g.stroke();tex.ground=c}
{const RM=7,HT=3.5,co=mesh('concrete',null),gd=mesh('ground',null),items=[];
for(let k=0;k<4;k++){const a=k*Math.PI/2,C=Math.cos(a),S=Math.sin(a),P=(x,y)=>[+(x*C+RM*-S).toFixed(3),y,+(x*S+RM*C).toFixed(3)];co.grid((u,v)=>P(RM-u*2*RM,v*HT),8,3,(u,v)=>[u*4,-v],[.92,.95,.86])}
co.grid((u,v)=>[-RM+u*2*RM,HT,-RM+v*2*RM],8,8,(u,v)=>[u*4,v*4],[.5,.52,.47]);gd.grid((u,v)=>[-RM+u*2*RM,0,RM-v*2*RM],10,10,(u,v)=>[u,v],[1,1,.95],.86);
const bx=(p,z,c)=>items.push({k:'box',t:c,p:p.map(f2),s:z,all:1,u:[1,1],v:[1,1]});
for(const x of [-1,1])for(const z of [-1,1]){bx([x*5.3,HT/2,z*5.3],[.7,HT,.7],'concrete');bx([x*5.3,.45,z*5.3],[.74,.9,.74],'#4d2f22')}
for(const z of [-3.4,0,3.4])bx([0,HT-.16,z],[2*RM,.32,.34],'#3c3f38');
const tube=(a,b,rad,col)=>{const m=mesh('plain',null),d=[b[0]-a[0],b[1]-a[1],b[2]-a[2]],l=Math.hypot(...d),w=d.map(q=>q/l),up=Math.abs(w[1])>.9?[1,0,0]:[0,1,0],x=[w[1]*up[2]-w[2]*up[1],w[2]*up[0]-w[0]*up[2],w[0]*up[1]-w[1]*up[0]],xl=Math.hypot(...x),X=x.map(q=>q/xl),Y=[w[1]*X[2]-w[2]*X[1],w[2]*X[0]-w[0]*X[2],w[0]*X[1]-w[1]*X[0]],P=(o,k)=>{const an=k/10*6.28318;return o.map((q,i)=>q+(X[i]*Math.cos(an)+Y[i]*Math.sin(an))*rad)};for(let k=0;k<10;k++)m.quad(P(a,k+1),P(a,k),P(b,k),P(b,k+1),[0,0],[0,0],[0,0],[0,0],L(col));items.push(m.item())};
tube([-6.7,3.05,-RM],[-6.7,3.05,RM],.13,'#6a4a36');tube([-6.4,3.2,-RM],[-6.4,3.2,RM],.08,'#5d6258');tube([6.7,2.9,-RM],[6.7,2.9,RM],.16,'#56594f');tube([6.75,0,-2.2],[6.75,2.9,-2.2],.1,'#6e4228');tube([-RM,3,6.7],[RM,3,6.7],.12,'#5b4435');tube([-6.72,0,2.6],[-6.72,3.05,2.6],.09,'#5d6258');
// a door, a crate, a pipe valve
bx([2.6,1.05,-6.95],[1.15,2.1,.1],'#3b2a22');bx([2.6,2.45,-6.93],[.7,.22,.12],'#7c1d16');bx([-5.9,.35,-5.9],[.8,.7,.8],'#5a4a34');bx([-5.8,.95,-5.95],[.55,.5,.55],'#4a3e30');
items.push(co.item(),gd.item());
// People, made of soft shapes, dark enough that nobody has a face.
const person=(pose,coat,legs,tall)=>{const o=[];const ell=(c,s,col,tilt=[0,0])=>{const n=8,m=6,P=(i,j)=>{const a=i/n*6.28318,b=j/m*Math.PI-Math.PI/2,v=[Math.cos(b)*Math.cos(a),Math.sin(b),Math.cos(b)*Math.sin(a)];let p=[v[0]*s[0],v[1]*s[1],v[2]*s[2]],q=[v[0]/s[0],v[1]/s[1],v[2]/s[2]];const l=Math.hypot(...q);q=q.map(k=>k/l);for(const w of [p,q]){let [x,y,z]=w;[x,y]=[x*Math.cos(tilt[0])-y*Math.sin(tilt[0]),x*Math.sin(tilt[0])+y*Math.cos(tilt[0])];[y,z]=[y*Math.cos(tilt[1])-z*Math.sin(tilt[1]),y*Math.sin(tilt[1])+z*Math.cos(tilt[1])];w[0]=x;w[1]=y;w[2]=z}return [...p.map((k,i)=>+((k+c[i])*tall).toFixed(3)),...q.map(k=>+k.toFixed(2)),...col]};for(let i=0;i<n;i++)for(let j=0;j<m;j++){const a=P(i,j),b=P(i+1,j),d=P(i,j+1),e=P(i+1,j+1);o.push(...a,...d,...e,...a,...e,...b)}};
 const limb=(a,b,r0,col)=>{const d=[b[0]-a[0],b[1]-a[1],b[2]-a[2]],l=Math.hypot(...d),tz=Math.atan2(-d[0],Math.hypot(d[1],d[2]))*1,tx=Math.atan2(d[2],d[1]);ell([(a[0]+b[0])/2,(a[1]+b[1])/2,(a[2]+b[2])/2],[r0,l/2+r0*.75,r0],col,[tz,tx])};
 const k=L(coat).map(q=>+q.toFixed(3)),e=L(legs).map(q=>+q.toFixed(3)),sk=L('#33231b').map(q=>+q.toFixed(3)),h=L('#17110d').map(q=>+q.toFixed(3));
 ell([0,1.62,.02],[.095,.125,.11],sk);ell([0,1.665,-.012],[.106,.108,.12],h);limb([0,1.42,0],[0,1.54,.01],.055,sk);
 ell([0,1.2,0],[.235,.3,.15],k);ell([0,.98,0],[.215,.26,.15],k);limb([-.15,1.39,-.01],[.15,1.39,-.01],.1,k);if(pose%2)ell([0,1.6,-.03],[.135,.165,.145],k);else ell([0,1.47,-.05],[.14,.075,.11],k);
 for(const x of [-1,1]){limb([x*.1,.92,0],[x*.12,.5,.02],.105,e);limb([x*.12,.5,.02],[x*.13,.1,-.02],.082,e);ell([x*.135,.045,.06],[.055,.05,.13],h);
  const sh=[x*.215,1.36,0];let el,ha;if(pose==0){el=[x*.29,1.08,-.01];ha=[x*.27,.82,.08]}else if(pose==1){el=[x*.29,1.1,.05];ha=[-x*.06,1.16,.2]}else if(pose==2){if(x>0){el=[x*.36,1.5,.1];ha=[x*.3,1.82,.16]}else{el=[x*.3,1.09,.02];ha=[x*.27,.84,.12]}}else{el=[x*.31,1.12,.12];ha=[x*.14,1.36,.27]}
  limb(sh,el,.078,k);limb(el,ha,.066,k);ell(ha,[.048,.055,.048],sk)}
 return o};
const kinds=[person(0,'#1c1e1c','#191b22',1.02),person(1,'#2b2420','#15161a',1),person(2,'#222a30','#1a1714',.97),person(3,'#33302a','#17181c',1.03),person(0,'#3a1f1c','#14151a',.95),person(1,'#191a1d','#20211f',1.05)];
const crowd=[];for(let i=0;i<28;i++){const back=i>=14,n=14,a=((back?i-14:i)+(back?.5:0)+rr(-.18,.18))/n*6.28318,d=back?rr(4.5,5.2):rr(3.4,3.9);crowd.push([Math.floor(R()*6),f2(Math.sin(a)*d),f2(Math.cos(a)*d),f2(a+Math.PI+rr(-.25,.25)),f2(R()*6)])}
layouts.basement={depth:0,repeat:1,blocks:[items],cars:[],kinds,crowd,set:{fog:['#0f120c',7,26],sky:'dark',height:1.5,pace:1,floor:{t:'dark',scale:1,mirror:.55},bloom:[.5,.45,.7],sway:0,lit:1}}}
window.layouts=layouts;
// Preview
window.draw=(name,W,H,go,beat)=>{const Q=layouts[name],S=Q.set,r=new T.WebGLRenderer({antialias:true,preserveDrawingBuffer:true});r.setSize(W,H);document.body.innerHTML='';document.body.append(r.domElement);r.toneMapping=T.NoToneMapping;
 const s=new T.Scene();s.fog=new T.Fog(...S.fog);const st=new T.CanvasTexture(tex[S.sky]);st.colorSpace=T.SRGBColorSpace;s.background=st;const cam=new T.PerspectiveCamera(58,W/H,.1,260);cam.position.set(0,S.height,0);cam.rotation.x=.053;if(S.lit){const a=go*.12;cam.position.set(Math.sin(a)*2.5,S.height,Math.cos(a)*2.5);cam.lookAt(-Math.sin(a)*3,1.62,-Math.cos(a)*3);r.shadowMap.enabled=true;const q=[Math.sin(go*1.7)*.26,2.55,Math.cos(go*1.3)*.2],l=new T.SpotLight('#ffdc94',17,16,1.36,.35,.9);l.position.set(...q);l.target.position.set(q[0]*1.6,0,q[2]*1.6);l.castShadow=true;l.shadow.mapSize.set(1024,1024);l.shadow.radius=3;l.shadow.bias=-.002;s.add(l,l.target);const o=new T.PointLight('#ffd890',1.1,9,1);o.position.set(...q);s.add(o,new T.AmbientLight('#6a7856',.55));const b=new T.Mesh(new T.SphereGeometry(.055,16,12),new T.MeshBasicMaterial({color:new T.Color(4,3.4,2)}));b.position.set(...q);s.add(b);for(const [rad,al] of [[.8,.5],[2.4,.2]]){const h=new T.Sprite(new T.SpriteMaterial({map:new T.CanvasTexture(tex.halo),color:'#ffd27a',opacity:al,depthWrite:false,transparent:true}));h.scale.setScalar(rad*1.3);h.position.set(...q);s.add(h)}
 for(const w of Q.crowd){const o=Q.kinds[w[0]],g=new T.BufferGeometry(),p=[],n=[],c=[];for(let i=0;i<o.length;i+=9){p.push(...o.slice(i,i+3));n.push(...o.slice(i+3,i+6));c.push(...o.slice(i+6,i+9))}g.setAttribute('position',new T.Float32BufferAttribute(p,3));g.setAttribute('normal',new T.Float32BufferAttribute(n,3));g.setAttribute('color',new T.Float32BufferAttribute(c,3));const m=new T.Mesh(g,new T.MeshLambertMaterial({vertexColors:true,side:T.DoubleSide}));m.castShadow=m.receiveShadow=true;m.position.set(w[1],0,w[2]);m.rotation.y=w[3];s.add(m)}}
 const tx={};for(const k in tex){const t=tx[k]=new T.CanvasTexture(tex[k]);t.colorSpace=T.SRGBColorSpace;t.wrapS=t.wrapT=T.RepeatWrapping;t.anisotropy=8}
 const mat=(t,rep,g=1,o)=>{const m=S.lit?new T.MeshLambertMaterial():new T.MeshBasicMaterial();if(t[0]=='#')m.color.set(t);else{m.map=tx[t].clone();m.map.repeat.set(...(rep||[1,1]));if(o)m.map.offset.set(...o);m.map.needsUpdate=true}m.color.multiplyScalar(g*(g>1.2?1+beat*.35:1));return m};
 const halo=q=>{const m=new T.Sprite(new T.SpriteMaterial({map:tx.halo,color:q.c,opacity:q.a||.8,depthWrite:false,transparent:true}));m.scale.setScalar(q.r*2);m.position.set(...q.p);return m};
 const soft={flame:1,halo:1};
 const raw=q=>{const g=new T.BufferGeometry(),p=[],u=[],c=[];let thin=soft[q.t];for(let i=0;i<q.tris.length;i+=9){p.push(...q.tris.slice(i,i+3));u.push(q.tris[i+3],1-q.tris[i+4]);c.push(...q.tris.slice(i+5,i+9));if(q.tris[i+8]<1)thin=1}g.setAttribute('position',new T.Float32BufferAttribute(p,3));g.setAttribute('uv',new T.Float32BufferAttribute(u,2));g.setAttribute('color',new T.Float32BufferAttribute(c,4));if(S.lit)g.computeVertexNormals();const K=S.lit?T.MeshLambertMaterial:T.MeshBasicMaterial;return new T.Mesh(g,new K({map:tx[q.t]||null,vertexColors:true,side:T.DoubleSide,transparent:!!thin,depthWrite:!soft[q.t]}))};
 for(let i=0;i<Q.repeat;i++){const G=new T.Group();G.position.z=-i*Q.depth+(Q.depth?go%Q.depth:0);for(const q of Q.blocks[i%Q.blocks.length]){if(q.k=='box'){const a=mat(q.t,q.u,q.g,q.o),c=mat(q.e||q.t,q.v,q.e?1:q.g,q.o),d=mat(q.t[0]=='#'?q.t:'#0b0a10');const m=new T.Mesh(new T.BoxGeometry(...q.s),[c,c,d,d,a,a]);m.position.set(...q.p);m.castShadow=m.receiveShadow=true;G.add(m)}else if(q.k=='mesh'){const m=raw(q);m.receiveShadow=true;m.castShadow=q.t=='plain';G.add(m)}else G.add(halo(q))}s.add(G)}
 if(S.env){const e=new T.CanvasTexture(tex[S.env[0]]);e.colorSpace=T.SRGBColorSpace;e.mapping=T.EquirectangularReflectionMapping;s.environment=e;s.environmentIntensity=S.env[1]}
 if(window.carB)(Q.cars||[]).slice(0,6).forEach((c,i)=>{const G=new T.Group(),on=i%2==0;for(const p of carJ.parts){const g=new T.BufferGeometry(),d=new DataView(carB),P=new Float32Array(p.count*3),Nn=new Float32Array(p.count*3);for(let k=0;k<p.count*3;k++){P[k]=d.getInt16(p.at+k*2-0+0+Math.floor(0),true)/1e4;}for(let k=0;k<p.count;k++)for(let q=0;q<3;q++){Nn[k*3+q]=d.getInt8(p.at+p.count*6+k*3+q)/127}g.setAttribute('position',new T.BufferAttribute(P,3));g.setAttribute('normal',new T.BufferAttribute(Nn,3));g.setIndex(new T.BufferAttribute(new Uint32Array(carB,p.indexAt,p.indices),1));
  const K={paint:{color:c[0],metalness:c[1],roughness:c[2],clearcoat:1,clearcoatRoughness:.04},trim:{color:'#0b0b0e',metalness:.6,roughness:.3},black:{color:'#060607',roughness:.8},glass:{color:'#05060a',metalness:.9,roughness:.05},chrome:{color:'#c8c8d0',metalness:1,roughness:.12},rim:{color:'#1a1a20',metalness:.8,roughness:.3},tire:{color:'#0a0a0b',roughness:.9},head:{color:'#000',emissive:'#dcebff',emissiveIntensity:on?4:.3},tail:{color:'#200',emissive:'#ff1420',emissiveIntensity:3}}[p.name];G.add(new T.Mesh(g,new T.MeshPhysicalMaterial(K)))}
  for(const h of carJ.halos)if(!!h.back!=on)G.add(halo(h));G.position.set(on?S.lanes[0]:S.lanes[1],0,-7.5-i*8);if(!on)G.rotation.y=Math.PI;s.add(G)});
 const mir=new Reflector(new T.PlaneGeometry(600,600),{textureWidth:W*.4,textureHeight:H*.4,color:new T.Color().setScalar(S.floor.mirror)});mir.rotation.x=-Math.PI/2;mir.position.y=-.03;s.add(mir);
 const rd=new T.Mesh(new T.PlaneGeometry(600,600),new T.MeshBasicMaterial({map:tx[S.floor.t].clone(),transparent:true,blending:T.AdditiveBlending}));rd.material.map.repeat.set(600*S.floor.scale,600*S.floor.scale);rd.material.map.needsUpdate=true;rd.rotation.x=-Math.PI/2;rd.position.y=-.025;s.add(rd);
 const c=new EffectComposer(r);c.addPass(new RenderPass(s,cam));c.addPass(new UnrealBloomPass(new T.Vector2(W,H),S.bloom[0]*.7+beat*S.bloom[1]*.7,.6,S.bloom[2]));c.addPass(new OutputPass());c.render()};
const PNG={halo:1,flame:1};window.out=()=>{const o={};for(const k in tex)o[k]=tex[k].toDataURL(PNG[k]?'image/png':'image/jpeg',.84);return o};window.ok=1;
