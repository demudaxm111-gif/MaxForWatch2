import os,struct,plistlib,subprocess
from pathlib import Path
p=Path("Payload/Ryadom.app")
icons=[]
for size,name in [(76,'AppIcon76'),(152,'AppIcon76@2x'),(167,'AppIcon83.5@2x'),(40,'AppIcon40'),(80,'AppIcon40@2x')]:
 subprocess.run(['sips','-z',str(size),str(size),'Icon.png','--out',str(p/(name+'.png'))],check=True,stdout=subprocess.DEVNULL)
 icons.append(name+'.png')
meta=dict(CFBundleIdentifier='com.demudaxm.ryadompad',CFBundleInfoDictionaryVersion='6.0',CFBundleDevelopmentRegion='ru',CFBundleName='Ryadom',CFBundleDisplayName='Рядом',CFBundleExecutable='Ryadom',CFBundlePackageType='APPL',CFBundleShortVersionString='1.0',CFBundleVersion='2',CFBundleSupportedPlatforms=['iPhoneOS'],LSRequiresIPhoneOS=True,MinimumOSVersion='9.0',UIDeviceFamily=[2],UIRequiredDeviceCapabilities=['armv7'],UIRequiresFullScreen=True,UISupportedInterfaceOrientations=['UIInterfaceOrientation'+d for d in ['Portrait','PortraitUpsideDown','LandscapeLeft','LandscapeRight']],NSMicrophoneUsageDescription='Для записи голосовых сообщений после нажатия кнопки.',NSPhotoLibraryUsageDescription='Для выбора фотографии перед отправкой.',CFBundleIconFiles=icons)
meta.update(NSCameraUsageDescription='Для видеосвязи только по кнопке камеры.',NSLocalNetworkUsageDescription='Для связи с соседними устройствами.',NSBonjourServices=['_ryadom-msg._tcp','_ryadom-msg._udp'])
meta['CFBundleIcons~ipad']={'CFBundlePrimaryIcon':{'CFBundleIconFiles':icons}}
(p/'Info.plist').write_bytes(plistlib.dumps(meta))
data=Path('armv7.slice').read_bytes()
magic,cpu,sub,kind,num=struct.unpack_from('<5I',data)
assert magic==0xfeedface and cpu==12 and sub&255==9 and kind==2
i=28;minimum=None
for _ in range(num):
 cmd,size=struct.unpack_from('<II',data,i)
 if cmd==0x25:minimum=struct.unpack_from('<I',data,i+8)[0]
 if cmd==0x32:minimum=struct.unpack_from('<I',data,i+12)[0]
 i+=size
assert minimum==0x90000,minimum
data=Path('arm64.slice').read_bytes()
assert struct.unpack_from('<II',data)==(0xfeedfacf,0x100000c)
assert not subprocess.call(['xcrun','lipo',str(p/'Ryadom'),'-verify_arch','armv7','arm64'])
print('PASS: ARMv7 and arm64 iPad, minimum iOS 9.0')
