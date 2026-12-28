# ставит фразы на паузы голоса: минимальная ошибка длительности по числу букв
import subprocess,re,json
from lines3 import R
num={'47%':'сорок семь процентов','79%!':'семьдесят девять','38':'тридцать восемь','27':'двадцать семь','5':'пять','40':'сорок','47%':'сорок семь процентов','79%':'семьдесят девять','26':'двадцать шесть','8':'восьми','—':'','122':'сто двадцать два','80':'восемьдесят','58':'пятьдесят восемь','3D':'три дэ'}
out={}
for k,s in R.items():
    L=[p for para in s.split('||') for p in para.split('|')]; parend=set(); n=0
    for para in s.split('||'): n+=len(para.split('|')); parend.add(n-1)
    ln=lambda x:sum(len(num.get(w,w)) for w in re.sub(r'[*«»]','',x).split())+len(x.split())*.6+1.5
    e=subprocess.run(['ffmpeg','-i',f'au/{k}.mp3','-af','silencedetect=n=-36dB:d=0.09','-f','null','-'],capture_output=True,text=True).stderr
    dur=float(subprocess.run(['ffprobe','-v','error','-show_entries','format=duration','-of','csv=p=0',f'au/{k}.mp3'],capture_output=True,text=True).stdout)
    S=[(float(a),float(b)) for a,b in re.findall(r'silence_start: (-?[\d.]+).*?silence_end: ([\d.]+)',e,re.S)]
    t0=S[0][1] if S and S[0][0]<.05 else 0; S=[x for x in S if x[0]>.05]; tend=S[-1][0] if S and S[-1][1]>dur-.25 else dur; S=[x for x in S if x[1]<=dur-.25]
    # кандидаты границ: паузы + (дёшево запрещены) середины речи
    C=[(a,b,b-a) for a,b in S]; sp=(tend-t0-sum(c[2] for c in C))/sum(map(ln,L))
    G=[]; x=t0+.3
    while x<tend-.3:
        if all(x<a-.12 or x>b+.12 for a,b,_ in C): G.append((x,x,0))
        x+=.12
    B=[(t0,t0,9)]+sorted(C+G)+[(tend,tend,9)]; N=len(L); M=len(B); INF=1e9
    def spoken(h,j): return B[j][0]-B[h][1]-sum(c[2] for c in B[h+1:j])
    def skip(h,j): return sum(max(0,c[2]-.12)*22 for c in B[h+1:j])
    D=[[INF]*M for _ in range(N+1)]; P=[[0]*M for _ in range(N+1)]; D[0][0]=0
    for i in range(1,N+1):
        w=ln(L[i-1])*sp
        for j in range(1,M):
            q=B[j][2]; bon=min(q,.6)*(6 if i-1 in parend else 3); pen=0 if q else (14 if i-1 in parend else 3)
            for h in range(j-1,-1,-1):
                if B[j][0]-B[h][1]>w*2.2+.8: break
                if D[i-1][h]>=INF: continue
                c=((spoken(h,j)-w)/(.18+.16*w))**2+skip(h,j)+pen-bon
                if D[i-1][h]+c<D[i][j]: D[i][j]=D[i-1][h]+c; P[i][j]=h
    j=M-1; seg=[]
    for i in range(N,0,-1): h=P[i][j]; seg.append((round(B[h][1],2),round(B[j][0],2),L[i-1],(i-1) in parend)); j=h
    seg.reverse(); out[k]=dict(dur=dur,seg=seg); print('==',k,round(dur,1),'ош',round(D[N][M-1],1)); print(' '.join(f"{a}-{b}:{re.sub('[*]','',t)[:14]}({(b-a)/(ln(t)*sp):.1f})" for a,b,t,_ in seg))
json.dump(out,open('fit3.json','w'),ensure_ascii=False)
