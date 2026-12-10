import json, struct, zlib
from pathlib import Path

root = Path("MemoryWalk/Assets.xcassets")
icon = root / "AppIcon.appiconset"
icon.mkdir(parents=True, exist_ok=True)
(root / "Contents.json").write_text(json.dumps({"info":{"author":"xcode","version":1}}))
(icon / "Contents.json").write_text(json.dumps({"images":[{"filename":"AppIcon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}))
def chunk(tag, data):
    return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data)&0xffffffff)
n=1024
points=[(240,740),(390,490),(610,600),(780,260)]
def distance(x,y,a,b):
    dx,dy=b[0]-a[0],b[1]-a[1]
    t=max(0,min(1,((x-a[0])*dx+(y-a[1])*dy)/(dx*dx+dy*dy)))
    return (x-a[0]-t*dx)**2+(y-a[1]-t*dy)**2
rows=[]
for y in range(n):
    row=bytearray()
    for x in range(n):
        route=any(distance(x,y,a,b)<38**2 for a,b in zip(points,points[1:]))
        dot=any((x-a)**2+(y-b)**2<65**2 for a,b in (points[0],points[-1]))
        row.extend((255,210,112) if dot else (245,245,230) if route else (24,83,77))
    rows.append(b"\x00"+row)
png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",n,n,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(b"".join(rows)))+chunk(b"IEND",b"")
(icon/"AppIcon.png").write_bytes(png)
assert struct.unpack(">II",png[16:24])==(1024,1024) and png[25]==2
