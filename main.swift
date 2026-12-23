import Metal
import AVFoundation
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
import Foundation
import simd
import VideoToolbox
setvbuf(stdout,nil,_IOLBF,0)
struct U { var sun=SIMD4<Float>(),sunE=SIMD4<Float>(),lens=SIMD4<Float>(),time=SIMD4<Float>(),air=SIMD4<Float>(),sand=SIMD4<Float>(),amb=SIMD4<Float>(); var dims=SIMD4<UInt32>() }
struct Atm { var bR=SIMD4<Float>(),bD=SIMD4<Float>(),ssa=SIMD4<Float>(),ph=SIMD4<Float>(),E0=SIMD4<Float>() }
var args:[String:String]=[:]; do{ var i=1; let a=CommandLine.arguments; while i+1<a.count { args[a[i]]=a[i+1]; i+=2 } }
func D(_ k:String,_ d:Double)->Double{ Double(args["--"+k] ?? "") ?? d }
let W=Int(D("w",1920)),H=Int(D("h",1080)),spp=Int(D("spp",8)),dur=D("dur",120),fps=Int(D("fps",120)),HX=Int(D("hx",8192)),HZ=Int((Double(HX)*0.6/8).rounded())*8,duty=D("duty",0.8)
let LX=1600.0,LZ=960.0, dev=MTLCreateSystemDefaultDevice()!, q=dev.makeCommandQueue()!
let opt=MTLCompileOptions(); opt.mathMode = .fast
let lib:MTLLibrary; do{ lib=try dev.makeLibrary(source:String(contentsOfFile:args["--shader"] ?? "shaders.metal",encoding:.utf8),options:opt) } catch { print("\(error)".split(separator:"\n").filter{$0.contains("error")}.prefix(12).joined(separator:"\n")); exit(1) }
func pipe(_ n:String)->MTLComputePipelineState{ try! dev.makeComputePipelineState(function:lib.makeFunction(name:n)!) }
func tex(_ w:Int,_ h:Int,_ f:MTLPixelFormat,mips:Bool=false,shared:Bool=false)->MTLTexture{ let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:f,width:w,height:h,mipmapped:mips); d.usage=[.shaderRead,.shaderWrite]; d.storageMode=shared ? .shared:.private; return dev.makeTexture(descriptor:d)! }
func run(_ cb:MTLCommandBuffer,_ p:MTLComputePipelineState,_ t:[MTLTexture],_ w:Int,_ h:Int,_ set:(MTLComputeCommandEncoder)->Void={_ in}){ let e=cb.makeComputeCommandEncoder()!; e.setComputePipelineState(p); for (i,x) in t.enumerated(){e.setTexture(x,index:i)}; set(e); e.dispatchThreads(MTLSize(width:w,height:h,depth:1),threadsPerThreadgroup:MTLSize(width:8,height:8,depth:1)); e.endEncoding() }
func go(_ f:(MTLCommandBuffer)->Void){ let cb=q.makeCommandBuffer()!; f(cb); cb.commit(); cb.waitUntilCompleted(); if let e=cb.error{print("GPU",e); exit(1)}; if duty<1 { usleep(UInt32(max(0,(cb.gpuEndTime-cb.gpuStartTime)*(1/duty-1)*1e6))) } }
func set<T>(_ e:MTLComputeCommandEncoder,_ v:T,_ i:Int){ var x=v; e.setBytes(&x,length:MemoryLayout<T>.stride,index:i) }
func mip(_ t:MTLTexture){ go{ let b=$0.makeBlitCommandEncoder()!; b.generateMipmaps(for:t); b.endEncoding() } }
func upload(_ t:MTLTexture,_ p:UnsafeRawPointer,_ bpr:Int){ t.replace(region:MTLRegionMake2D(0,0,t.width,t.height),mipmapLevel:0,withBytes:p,bytesPerRow:bpr) }

// ---- light: sunlight and sky through air and mineral dust
let sunAz=D("sunaz",60)*Double.pi/180, sunEl=D("sunel",15)*Double.pi/180
var u=U(); u.sun=SIMD4(Float(sin(sunAz)*cos(sunEl)),Float(sin(sunEl)),Float(cos(sunAz)*cos(sunEl)),100)
var atm=Atm(); let Hd=D("hd",1.3), aod=D("aod",0.30), bd=aod/Hd
atm.bR=SIMD4(0.0058,0.0128,0.0305,8.0); atm.bD=SIMD4(Float(bd*0.98),Float(bd*1.0),Float(bd*1.05),Float(Hd)); atm.ssa=SIMD4(Float(D("ssr",0.975)),Float(D("ssg",0.925)),Float(D("ssb",0.835)),0); atm.ph=SIMD4(Float(D("g1",0.68)),-0.05,Float(D("gm",0.22)),0)
let e0=D("sunpow",11.0); atm.E0=SIMD4(Float(e0*1.02),Float(e0*0.985),Float(e0*0.95),0)
func transm(_ mu:Double)->SIMD3<Double>{ let r=6360.0,D=(-r*mu+(r*r*(mu*mu-1)+6400.0*6400.0).squareRoot()); var od=SIMD3<Double>(),pr=0.0; for i in 1...200 { let x=Double(i)/200,t=D*x*x,m=0.5*(t+pr),h=max(0,(r*r+m*m+2*r*mu*m).squareRoot()-6360); let a=exp(-h/Double(atm.bR.w)),b=exp(-h/Hd); od+=(SIMD3(Double(atm.bR.x),Double(atm.bR.y),Double(atm.bR.z))*a+SIMD3(Double(atm.bD.x),Double(atm.bD.y),Double(atm.bD.z))*b)*(t-pr); pr=t }; return SIMD3(exp(-od.x),exp(-od.y),exp(-od.z)) }
let tr=transm(sin(sunEl)); u.sunE=SIMD4(atm.E0.x*Float(tr.x),atm.E0.y*Float(tr.y),atm.E0.z*Float(tr.z),Float(D("sunrad",0.0075)))
u.lens=SIMD4(Float(tan(D("fov",28) * .pi/360)),Float(W)/Float(H),Float(D("exp",1.0)),Float(D("vig",0.8))); u.air=SIMD4(1,0,Float(D("low",0.45)/1000),Float(D("lowh",45))); u.sand=SIMD4(Float(D("rip",0.012)),Float(D("mega",0.05)),Float(D("chute",0.42)),Float(D("foot",0.75))); u.dims=SIMD4(UInt32(W),UInt32(H),UInt32(spp),UInt32(D("debug",0)))

// ---- terrain
let t0=Date(); let NX=3072,NZ=1920
let surf=try! Data(contentsOf:URL(fileURLWithPath:args["--surf"] ?? "surf.bin")), rip=try! Data(contentsOf:URL(fileURLWithPath:args["--ripple"] ?? "ripple.f32")); let RN=Int(Double(rip.count/4).squareRoot())
let sT=tex(NX,NZ,.rgba32Float,shared:true),aT=tex(NX,NZ,.rgba32Float,shared:true),rT=tex(RN,RN,.r32Float,mips:true,shared:true)
surf.withUnsafeBytes{ upload(sT,$0.baseAddress!,NX*16); upload(aT,$0.baseAddress!+NX*NZ*16,NX*16) }
var ripRMS=0.0; rip.withUnsafeBytes{ let f=$0.bindMemory(to:Float.self); var g=[Float](f); var s=0.0; for x in g { s+=Double(x*x) }; ripRMS=(s/Double(g.count)).squareRoot(); let k=Float(0.25/ripRMS); for i in 0..<g.count { g[i]*=k }; upload(rT,g,RN*4) }; mip(rT)   // crest to trough is about 1
let slT=tex(RN,RN,.rgba16Float,mips:true); go{ run($0,pipe("bakeRipple"),[rT,slT],RN,RN) }; mip(slT)
let hT=tex(HX,HZ,.r32Float,mips:true); let pH=pipe("bakeHeight"); for y in stride(from:0,to:HZ,by:256){ go{ run($0,pH,[hT,sT,aT,rT],HX,256){ set($0,u,0); set($0,UInt32(y),1) } } }; mip(hT)
func readback(_ t:MTLTexture,_ lv:Int)->[Float]{ let w=max(1,t.width>>lv),h=max(1,t.height>>lv),b=dev.makeBuffer(length:w*h*4)!; go{ let e=$0.makeBlitCommandEncoder()!; e.copy(from:t,sourceSlice:0,sourceLevel:lv,sourceOrigin:MTLOrigin(),sourceSize:MTLSize(width:w,height:h,depth:1),to:b,destinationOffset:0,destinationBytesPerRow:w*4,destinationBytesPerImage:w*h*4); e.endEncoding() }; return Array(UnsafeBufferPointer(start:b.contents().bindMemory(to:Float.self,capacity:w*h),count:w*h)) }
let lv=HX/2048 > 1 ? Int(log2(Double(HX/2048))) : 0; let hs=readback(hT,lv), hw=HX>>lv, hh=HZ>>lv; let hmax=hs.max()!+0.6; u.sun.w=hmax
func ground(_ x:Double,_ z:Double)->Double{ var a=Int(floor(x/LX*Double(hw)))%hw,b=Int(floor(z/LZ*Double(hh)))%hh; if a<0{a+=hw}; if b<0{b+=hh}; return Double(hs[b*hw+a]) }
let zT=tex(HX/2,HZ/2,.rg16Float); let pZ=pipe("bakeHorizon"); for y in stride(from:0,to:HZ/2,by:128){ go{ run($0,pZ,[hT,zT],HX/2,128){ set($0,u,0); set($0,UInt32(y),1) } } }
let mT=tex(64,1,.rgba32Float,shared:true),kT=tex(1024,512,.rgba16Float); go{ run($0,pipe("bakeMS"),[mT],64,1){ set($0,atm,0); set($0,u,1) } }; do{ var m=[Float](repeating:0,count:256); mT.getBytes(&m,bytesPerRow:1024,from:MTLRegionMake2D(0,0,64,1),mipmapLevel:0); u.amb=SIMD4(m[0],m[1],m[2],0) }
go{ run($0,pipe("bakeSky"),[kT,mT],1024,512){ set($0,atm,0); set($0,u,1) } }
let GX=2048,GZ=1232; var gA=(0..<3).map{_ in tex(GX,GZ,.rgba16Float)},gB=(0..<3).map{_ in tex(GX,GZ,.rgba16Float)}; let pI=pipe("bakeGI"); for b in 0..<Int(D("bounces",3)) { for y in stride(from:0,to:GZ,by:112){ go{ run($0,pI,[hT,zT,kT]+gA+gB,GX,112){ set($0,u,0); set($0,SIMD2<UInt32>(UInt32(y),UInt32(b)),1) } } }; swap(&gA,&gB) }
let nd=MTLTextureDescriptor(); nd.textureType = .type3D; nd.pixelFormat = .r16Float; nd.width=128; nd.height=128; nd.depth=128; nd.usage=[.shaderRead,.shaderWrite]; nd.storageMode = .private; let nT=dev.makeTexture(descriptor:nd)!
go{ let e=$0.makeComputeCommandEncoder()!; e.setComputePipelineState(pipe("bakeNoise")); e.setTexture(nT,index:0); e.dispatchThreads(MTLSize(width:128,height:128,depth:128),threadsPerThreadgroup:MTLSize(width:8,height:8,depth:4)); e.endEncoding() }
let wT=tex(Int(D("wx",4096)),Int(D("wx",4096)*0.6),.rgba16Float),bT=tex(4096,2456,.r16Float,mips:true)   // airborne sand, and the crests it leaves from
go{ run($0,pipe("bakeBrink"),[sT,aT,bT],4096,2456) }; mip(bT)
print(String(format:"bake %.1fs  tallest %.1f m  sun %.2f %.2f %.2f  sky %.2f %.2f %.2f",Date().timeIntervalSince(t0),hmax,u.sunE.x,u.sunE.y,u.sunE.z,u.amb.x,u.amb.y,u.amb.z))

// ---- camera: one terrain period per loop, with the slow drift of a stabilised aerial shot
let yaw0=D("yaw",-22),pit0=D("pitch",-7),camH=D("camh",64),camX=D("camx",1250),camZ=D("camz",0),drift=D("drift",1)
func cam(_ ph:Double)->[SIMD3<Double>]{ let w=2*Double.pi*ph; func s(_ k:Double,_ p:Double)->Double{ sin(k*w+p) }
  let x=camX+5*s(1,0)+1.6*s(2,0.7)+0.35*drift*s(7,1.1)+0.12*drift*s(17,0.3), y=camH+2.2*s(1,1.1)+0.8*s(3,0.2)+0.22*drift*s(9,2.0)+0.07*drift*s(19,1.4), z=camZ+LZ*ph+0.5*drift*s(5,0.5)
  let yaw=(yaw0+0.8*s(1,0.4)+drift*(0.16*s(5,1.3)+0.055*s(13,0.2)+0.016*s(31,2.2)+0.006*s(67,0.9))) * .pi/180, pit=(pit0+0.25*s(1,2.0)+drift*(0.10*s(4,0.6)+0.040*s(11,1.9)+0.012*s(29,0.1)+0.005*s(71,1.2))) * .pi/180, rol=drift*(0.28*s(2,0.9)+0.10*s(7,0.1)+0.02*s(23,1.0)) * .pi/180
  let F=SIMD3(sin(yaw)*cos(pit),sin(pit),cos(yaw)*cos(pit)),R0=SIMD3(cos(yaw),0,-sin(yaw)),U0=cross(F,R0); let R=R0*cos(rol)+U0*sin(rol),Up=U0*cos(rol)-R0*sin(rol); return [SIMD3(x,y,z),R,Up,F] }
do{ var mn=1e9,at=0.0; for i in 0..<480 { let p=cam(Double(i)/480)[0]; let c=p.y-ground(p.x,p.z); if c<mn { mn=c; at=Double(i)/480 } }; print(String(format:"lowest flight clearance %.1f m at phase %.3f",mn,at)) }
if let m=args["--map"] { let f=fopen(m,"wb")!; fputs("P5\n\(hw) \(hh)\n255\n",f); var o=[UInt8](repeating:0,count:hw*hh); for z in 0..<hh { for x in 0..<hw { let g=hs[z*hw+(x+1)%hw]-hs[z*hw+(x+hw-1)%hw],k=hs[((z+1)%hh)*hw+x]-hs[((z+hh-1)%hh)*hw+x]; let d=Float(LX)/Float(hw)*2; let l=(-g/d*u.sun.x-k/d*u.sun.z+u.sun.y)/(1+(g*g+k*k)/d/d).squareRoot(); o[(hh-1-z)*hw+x]=UInt8(max(0,min(255,(l*1.5+0.12)*255))) } }; fwrite(o,1,o.count,f); fclose(f) }

let pR=pipe("render"),pP=pipe("prepass"),pW=pipe("bakeWind"),pD=pipe("downsample"),pU=pipe("upsample"),pG=pipe("grade"),pY=pipe("toYUV")
let NB=7,hdr=tex(W,H,.rgba16Float),ldr=tex(W,H,.rgba16Float),pre=tex((W+7)/8,(H+7)/8,.r32Float); var dn:[MTLTexture]=[],up:[MTLTexture]=[]; do{ var w=W,h=H; for _ in 0..<NB { w=max(1,w/2);h=max(1,h/2); dn.append(tex(w,h,.rgba16Float)); up.append(tex(w,h,.rgba16Float)) } }
func encodeFrame(_ cb:MTLCommandBuffer,_ phase:Double,_ shutter:Double,_ frame:Int){ var v=u; v.time=SIMD4(Float(phase),Float(shutter),Float(frame),Float(D("wind",1))); let a=cam(phase),b=cam(phase+shutter); var c:[SIMD4<Float>]=[]; for i in 0..<4 { for p in [a[i],b[i]] { c.append(SIMD4(Float(p.x),Float(p.y),Float(p.z),0)) } }
  run(cb,pW,[bT,aT,wT,sT],wT.width,wT.height){ set($0,v,0) }
  run(cb,pP,[hT,pre,sT],pre.width,pre.height){ set($0,v,0); $0.setBytes(&c,length:128,index:1) }
  let bands=max(1,W*H*spp/(1<<23)),bh=((H/bands+7)/8)*8; for y in stride(from:0,to:H,by:bh){ run(cb,pR,[hT,zT,kT]+gA+[aT,rT,slT,nT,pre,wT,hdr,sT],W,min(bh,H-y)){ set($0,v,0); $0.setBytes(&c,length:128,index:1); set($0,UInt32(y),2); set($0,atm,3) } }
  var src=hdr; for i in 0..<NB { run(cb,pD,[src,dn[i]],dn[i].width,dn[i].height); src=dn[i] }; var lo=dn[NB-1]; for i in stride(from:NB-2,through:0,by:-1){ run(cb,pU,[lo,dn[i],up[i]],up[i].width,up[i].height); lo=up[i] }
  run(cb,pG,[hdr,lo,ldr],W,H){ set($0,v,0) } }
let N=Int(dur*Double(fps)),shutter=0.5/Double(N)

if let out=args["--png"] { for (k,ps) in (args["--phases"] ?? "0").split(separator:",").enumerated(){
  let cb=q.makeCommandBuffer()!; encodeFrame(cb,Double(ps)!,shutter,Int(Double(ps)!*Double(N))); let bpr=W*8,buf=dev.makeBuffer(length:bpr*H,options:.storageModeShared)!,b=cb.makeBlitCommandEncoder()!
  b.copy(from:ldr,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(),sourceSize:MTLSize(width:W,height:H,depth:1),to:buf,destinationOffset:0,destinationBytesPerRow:bpr,destinationBytesPerImage:bpr*H); b.endEncoding(); cb.commit(); cb.waitUntilCompleted(); if let e=cb.error{print(e)}; print(String(format:"frame %@ gpu %.2fs",String(ps),cb.gpuEndTime-cb.gpuStartTime))
  let f=buf.contents().bindMemory(to:Float16.self,capacity:W*H*4); var o=[UInt16](repeating:65535,count:W*H*4); for i in 0..<W*H*4 where i%4 != 3 { o[i]=UInt16(max(0,min(1,Float(f[i])))*65535) }
  let cs=CGColorSpace(name:CGColorSpace.displayP3)!,data=o.withUnsafeBytes{Data($0)} as CFData; let img=CGImage(width:W,height:H,bitsPerComponent:16,bitsPerPixel:64,bytesPerRow:bpr,space:cs,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue|CGBitmapInfo.byteOrder16Little.rawValue),provider:CGDataProvider(data:data)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
  let d=CGImageDestinationCreateWithURL(URL(fileURLWithPath:out.replacingOccurrences(of:"%",with:"\(k)")) as CFURL,UTType.png.identifier as CFString,1,nil)!; CGImageDestinationAddImage(d,img,nil); CGImageDestinationFinalize(d) }
  exit(0) }

// ---- video: 10-bit HEVC, Display P3, layered so macOS can ease it to a stop
let first=Int(D("from",0)),count=Int(D("frames",Double(N))),url=URL(fileURLWithPath:args["--out"]!); try? FileManager.default.removeItem(at:url)
let wr=try! AVAssetWriter(outputURL:url,fileType:.mov); wr.shouldOptimizeForNetworkUse=true
let vs:[String:Any]=[AVVideoCodecKey:AVVideoCodecType.hevc,AVVideoWidthKey:W,AVVideoHeightKey:H,AVVideoColorPropertiesKey:[AVVideoColorPrimariesKey:AVVideoColorPrimaries_P3_D65,AVVideoTransferFunctionKey:AVVideoTransferFunction_IEC_sRGB,AVVideoYCbCrMatrixKey:AVVideoYCbCrMatrix_ITU_R_709_2],
 AVVideoCompressionPropertiesKey:[(args["--mbps"] != nil ? AVVideoAverageBitRateKey:AVVideoQualityKey):(args["--mbps"] != nil ? D("mbps",60)*1e6:D("q",0.8)),AVVideoProfileLevelKey:kVTProfileLevel_HEVC_Main10_AutoLevel as String,AVVideoExpectedSourceFrameRateKey:fps,AVVideoMaxKeyFrameIntervalKey:fps*5,"BaseLayerFrameRate":D("base",15),AVVideoAllowFrameReorderingKey:true]]
let inp=AVAssetWriterInput(mediaType:.video,outputSettings:vs); inp.expectsMediaDataInRealTime=false; inp.mediaTimeScale=240000
let ad=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:inp,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,kCVPixelBufferWidthKey as String:W,kCVPixelBufferHeightKey as String:H,kCVPixelBufferMetalCompatibilityKey as String:true,kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]])
wr.add(inp); guard wr.startWriting() else { print(wr.error!); exit(1) }; wr.startSession(atSourceTime:.zero); var tc:CVMetalTextureCache?; CVMetalTextureCacheCreate(nil,nil,dev,[kCVMetalTextureUsage as String:NSNumber(value:MTLTextureUsage([.shaderRead,.shaderWrite]).rawValue)] as CFDictionary,&tc)
let t1=Date(); for n in 0..<count { autoreleasepool{ let i=first+n; var pb:CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil,ad.pixelBufferPool!,&pb); var y:CVMetalTexture?,c:CVMetalTexture?
  CVMetalTextureCacheCreateTextureFromImage(nil,tc!,pb!,nil,.r16Unorm,W,H,0,&y); CVMetalTextureCacheCreateTextureFromImage(nil,tc!,pb!,nil,.rg16Unorm,W/2,H/2,1,&c)
  let cb=q.makeCommandBuffer()!; encodeFrame(cb,Double(i)/Double(N),shutter,i); run(cb,pY,[ldr,CVMetalTextureGetTexture(y!)!,CVMetalTextureGetTexture(c!)!],W/2,H/2); cb.commit(); cb.waitUntilCompleted(); if let e=cb.error{print("GPU",e);exit(1)}; let g=cb.gpuEndTime-cb.gpuStartTime
  while !inp.isReadyForMoreMediaData { usleep(1000) }; if !ad.append(pb!,withPresentationTime:CMTime(value:CMTimeValue(n)*CMTimeValue(240000/fps),timescale:240000)) { print("append",wr.error as Any); exit(1) }
  if duty<1 { usleep(UInt32(g*(1/duty-1)*1e6)) }   // rest between frames so the laptop is never flat out
  if (n+1)%(fps*2)==0||n==count-1 { let el=Date().timeIntervalSince(t1); print(String(format:"%d/%d  %.3fs/frame  left %.1f min",n+1,count,el/Double(n+1),el/Double(n+1)*Double(count-n-1)/60)) } } }
inp.markAsFinished(); let sm=DispatchSemaphore(value:0); wr.finishWriting{ sm.signal() }; sm.wait(); print(wr.status == .completed ? "done \(url.path)":"FAILED \(String(describing:wr.error))")
