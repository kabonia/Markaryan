"""check.py картинка.png число имя… — готовый ролик плотной лентой: столько кадров в строке, две строки на ролик."""
import sys; from engine import *; from PIL import Image,ImageDraw
V=OUT_DIR+'v/'
def main(out,names,n=16,rows=2,Wt=1920):
    im=[]; 
    for nm in names:
        v,_=read(V+nm+'.mp4'); T=len(v); w=Wt//n; h=round(w*v.shape[1]/v.shape[2]); a=Image.new('RGB',(Wt,rows*h+12),(30,30,30)); d=ImageDraw.Draw(a); d.text((2,0),nm+'  кадры через %.1f'%((T-1)/(n*rows-1)),fill=(255,220,90))
        for i in range(n*rows):
            f=round(i*(T-1)/(n*rows-1)); a.paste(Image.fromarray((v[f]*255+.5).astype(np.uint8)).resize((w,h),Image.LANCZOS),((i%n)*w,12+(i//n)*h)); d.text(((i%n)*w+2,13+(i//n)*h),str(f),fill=(255,60,60))
        im.append(a)
    o=Image.new('RGB',(Wt,sum(a.height for a in im))); y=0
    for a in im: o.paste(a,(0,y)); y+=a.height
    o.save(out)
if __name__=='__main__': main(sys.argv[1],sys.argv[3:],n=int(sys.argv[2]))
