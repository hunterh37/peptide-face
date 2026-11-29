"""Fetch two Pexels portraits, crop to face, synthesize collagen 'after' via local skin smoothing."""
import cv2, numpy as np, subprocess, sys
SRC={"woman":3762776,"man":10194769}
for name,pid in SRC.items():
    raw=f"/tmp/pf_{name}.jpg"; im=None
    subprocess.run(["curl","-sL",f"https://images.pexels.com/photos/{pid}/pexels-photo-{pid}.jpeg?auto=compress&cs=tinysrgb&w=1600",
                    "-A","Mozilla/5.0","-o",raw],check=True)
    im=cv2.imread(raw)
    sc=im.shape[1]/(467 if name=='woman' else 500); bx,by=((40,40) if name=='woman' else (60,5))
    x0,y0,W,H=int(bx*sc),int(by*sc),int(400*sc),int(500*sc)
    c=im[y0:y0+H,x0:x0+W]; c=cv2.resize(c,(960,1200),interpolation=cv2.INTER_AREA)
    cv2.imwrite(f"docs/img/{name}_before.jpg",c,[cv2.IMWRITE_JPEG_QUALITY,92])
    # after: frequency split smoothing of skin, preserve edges, add glow
    f=c.astype(np.float32)
    sm=cv2.bilateralFilter(c,15,40,15); sm=cv2.bilateralFilter(sm,9,25,9)
    sm=sm.astype(np.float32)
    # skin mask by YCrCb, feathered, excluding eyes/lips by saturation of detail
    ycc=cv2.cvtColor(c,cv2.COLOR_BGR2YCrCb); m=cv2.inRange(ycc,(0,133,77),(255,180,135)).astype(np.float32)/255
    m=cv2.GaussianBlur(cv2.morphologyEx(m,cv2.MORPH_OPEN,np.ones((5,5))),(0,0),9)[...,None]*0.6
    out=f*(1-m)+sm*m
    # keep a little texture so it stays photoreal
    detail=f-cv2.GaussianBlur(f,(0,0),3); out=out+detail*0.6*m
    # glow and firmness: soft bloom + slight contrast on midtones
    bl=cv2.GaussianBlur(out,(0,0),25); out=out+0.10*(bl-out)*m+6*m
    cv2.imwrite(f"docs/img/{name}_after.jpg",np.clip(out,0,255).astype(np.uint8),[cv2.IMWRITE_JPEG_QUALITY,92])
    print(name,(x0,y0,W,H))
