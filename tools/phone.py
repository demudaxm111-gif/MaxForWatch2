import struct,zlib,pathlib
def chunk(t,d):
 return struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d))
a=bytearray()
for y in range(1024):
 a.append(0)
 for x in range(1024):
  r=(x-512)**2+(y-512)**2
  a.extend((239,255,255) if 260**2<r<336**2 or (x-512)**2+(y-512)**2<105**2 else (19,69+y//9,218))
pathlib.Path('HuaSideload/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png').write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',1024,1024,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(a))+chunk(b'IEND',b''))
