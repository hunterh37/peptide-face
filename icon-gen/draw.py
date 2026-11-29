from PIL import Image, ImageDraw, ImageFilter
S=1024; K=4; W=S*K
bg=(9,9,8); fg=(243,241,234); beam=(143,199,153)
img=Image.new("RGB",(W,W),bg)
# soft vignette glow
g=Image.new("RGB",(W,W),bg); d=ImageDraw.Draw(g)
d.ellipse([W*.15,W*.12,W*.95,W*.92],fill=(28,40,30)); g=g.filter(ImageFilter.GaussianBlur(W*.12))
img=Image.blend(img,g,1.0)
# face profile (facing left), points in unit coords
P=[(.62,.12),(.50,.15),(.42,.22),(.385,.32),(.37,.40),(.33,.47),(.355,.50),(.37,.535),(.355,.565),(.37,.585),(.36,.61),
   (.385,.64),(.39,.69),(.43,.73),(.50,.745),(.56,.80),(.58,.90),(.86,.90),(.82,.70),(.84,.50),(.80,.28),(.72,.15)]
pts=[(x*W,y*W) for x,y in P]
mask=Image.new("L",(W,W),0); ImageDraw.Draw(mask).polygon(pts,fill=255)
face=Image.new("RGB",(W,W),(40,42,38))
# right of beam: rejuvenated (brighter), left: base
bx=int(W*.60)
fd=ImageDraw.Draw(face); fd.rectangle([bx,0,W,W],fill=(214,226,212))
fd.rectangle([0,0,bx,W],fill=(150,152,146))
img.paste(face,(0,0),mask)
# beam glow
gl=Image.new("RGB",(W,W),(0,0,0)); ImageDraw.Draw(gl).rectangle([bx-W*.012,W*.06,bx+W*.012,W*.94],fill=beam)
gl=gl.filter(ImageFilter.GaussianBlur(W*.03))
from PIL import ImageChops
img=ImageChops.add(img,gl)
ImageDraw.Draw(img).rectangle([bx-W*.004,W*.06,bx+W*.004,W*.94],fill=(220,245,225))
img.resize((S,S),Image.LANCZOS).save("App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")
