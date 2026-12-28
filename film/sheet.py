import sys,glob,os
from PIL import Image,ImageDraw
n=sys.argv[2:] or sorted(os.path.basename(f)[:-4] for f in glob.glob('raw/*.png')); C=int(os.environ.get('C',10)); w=int(os.environ.get('W',250)); h=int(w*2622/1206); R=(len(n)+C-1)//C
s=Image.new('RGB',(C*(w+6),R*(h+26)),(40,0,40)); d=ImageDraw.Draw(s)
for i,k in enumerate(n):
    im=Image.open(f'raw/{k}.png').convert('RGB').resize((w,h),Image.LANCZOS); g=ImageDraw.Draw(im)
    if os.environ.get('G'):
        z=w/506
        for y in range(0,1100,100): g.line((0,y*z,w,y*z),fill=(0,220,255)); g.text((1,y*z),str(y),fill=(0,255,255),font_size=int(15*z)+4)
        for x in range(0,506,100): g.line((x*z,0,x*z,h),fill=(0,220,255)); g.text((x*z,1),str(x),fill=(0,255,0),font_size=int(15*z)+4)
    X,Y=(i%C)*(w+6),(i//C)*(h+26); s.paste(im,(X,Y+24)); d.text((X+3,Y+3),k,fill=(255,255,0),font_size=17)
s.save(sys.argv[1],quality=86); print(s.size,len(n))
