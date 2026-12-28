import sys; sys.argv=['film.py','full','x']
from film import *
t=h0+1.05; bg,q=hand_frame('C',h0+2.2,h0,253,560,600)
u=pic('look-evening'); k=.62; us=cv2.resize(u,None,fx=k,fy=k,interpolation=cv2.INTER_AREA); uh,uw=us.shape[:2]
G=cv2.getPerspectiveTransform(np.float32([[0,0],[uw,0],[uw,uh],[0,uh]]),q); sc=cv2.warpPerspective(us,G,(W,H)); a=cv2.warpPerspective(SCR,cv2.getPerspectiveTransform(HS,q),(W,H))[...,None].astype(np.float32)/255
im=bg*(1-a)+sc*a; y=np.arange(H)[:,None,None]; im=im*(1-.72*np.exp(-((y-1500)/250)**2)); pi=Image.fromarray(np.clip(im,0,255).astype(np.uint8))
put(pi,sprite('*Дом* *в* *соснах*',128,1060),W/2,1450); put(pi,sprite('весь ремонт в одном телефоне',62,1000),W/2,1572); put(pi,pill('Полный обзор за 3 минуты',40),W/2,1672); pi.save('/tmp/claude-0/s/460156143347/scratchpad/film-v-sosnah/oblozhka.jpg',quality=94); pi.resize((540,960)).save('look/cover.jpg')
