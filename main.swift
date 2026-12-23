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
struct U { var camPos=SIMD4<Float>(), camDir=SIMD4<Float>(), sunDir=SIMD4<Float>(), lightDir=SIMD4<Float>(), misc=SIMD4<Float>(); var dims=SIMD4<UInt32>() }
var args:[String:String]=[:]; do{ var i=1; let a=CommandLine.arguments; while i+1<a.count { args[a[i]]=a[i+1]; i+=2 } }
func D(_ k:String,_ d:Double)->Double{ Double(args["--"+k] ?? "") ?? d }
let W=Int(D("w",1920)),H=Int(D("h",1080)),spp=Int(D("spp",4)),dur=D("dur",120),fps=Int(D("fps",60)),HR=Int(D("hr",8192))
let LX=1600.0,LZ=960.0
let dev=MTLCreateSystemDefaultDevice()!, q=dev.makeCommandQueue()!
let opt=MTLCompileOptions(); opt.mathMode = .fast
let lib=try! dev.makeLibrary(source:String(contentsOfFile:args["--shader"] ?? "shaders.metal",encoding:.utf8),options:opt)
func pipe(_ n:String)->MTLComputePipelineState{ try! dev.makeComputePipelineState(function:lib.makeFunction(name:n)!) }
let pH=pipe("bakeHeight"),pL=pipe("bakeLight"),pR=pipe("render"),pD=pipe("downsample"),pU=pipe("upsample"),pG=pipe("grade"),pY=pipe("toYUV"),pI=pipe("bakeGI"),pN=pipe("bakeNoise")
func tex(_ w:Int,_ h:Int,_ f:MTLPixelFormat,mips:Bool=false,shared:Bool=false)->MTLTexture{ let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:f,width:w,height:h,mipmapped:mips); d.usage=[.shaderRead,.shaderWrite]; d.storageMode=shared ? .shared:.private; return dev.makeTexture(descriptor:d)! }
func run(_ cb:MTLCommandBuffer,_ p:MTLComputePipelineState,_ t:[MTLTexture],_ w:Int,_ h:Int,_ set:(MTLComputeCommandEncoder)->Void={_ in}){ let e=cb.makeComputeCommandEncoder()!; e.setComputePipelineState(p); for (i,x) in t.enumerated(){e.setTexture(x,index:i)}; set(e); e.dispatchThreads(MTLSize(width:w,height:h,depth:1),threadsPerThreadgroup:MTLSize(width:8,height:8,depth:1)); e.endEncoding() }
func dir(_ az:Double,_ el:Double)->SIMD4<Float>{ let a=az * .pi/180,e=el * .pi/180; return SIMD4(Float(sin(a)*cos(e)),Float(sin(e)),Float(cos(a)*cos(e)),0) }

let yaw0=D("yaw",10), pitch0=D("pitch",-5.2), fov=D("fov",30), camH=D("camh",74), camX=D("camx",300), camZ=D("camz",0)
let sunAz=D("sunaz",62), sunEl=D("sunel",15), lAz=D("sunaz",62), lEl=D("sunel",15), expo=D("exp",1.0)
var base=U(); base.sunDir=dir(sunAz,sunEl); base.lightDir=dir(lAz,lEl); base.dims=SIMD4(UInt32(W),UInt32(H),UInt32(spp),0)

// ---- bake terrain, light and bounce, in tiles
let t0=Date(); let HX=HR*2
let sim=try! Data(contentsOf:URL(fileURLWithPath:args["--sim"] ?? "dunes.f32")); let sT0=tex(3200,1920,.r32Float,shared:true)
sim.withUnsafeBytes{ sT0.replace(region:MTLRegionMake2D(0,0,3200,1920),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:12800) }
let hT=tex(HX,HR,.r32Float,mips:true), lT=tex(HR,HR/2,.rgba16Float); var gT=tex(HR/2,HR/4,.rgba16Float), gP=tex(HR/2,HR/4,.rgba16Float)
func go(_ f:(MTLCommandBuffer)->Void){ let cb=q.makeCommandBuffer()!; f(cb); cb.commit(); cb.waitUntilCompleted(); if let e=cb.error{print("GPU",e); exit(1)} }
for y in stride(from:0,to:HR,by:512){ var yy=UInt32(y); go{ run($0,pH,[hT,sT0],HX,512){ $0.setBytes(&yy,length:4,index:0) } } }
go{ let b=$0.makeBlitCommandEncoder()!; b.generateMipmaps(for:hT); b.endEncoding() }
let rb=dev.makeBuffer(length:4096*(HR/16)*4)!; _=rb
var hmaxV:Float=0; do{ let lv=4,w=HX>>lv,h=HR>>lv; let bf=dev.makeBuffer(length:w*h*4)!; go{ let b=$0.makeBlitCommandEncoder()!; b.copy(from:hT,sourceSlice:0,sourceLevel:lv,sourceOrigin:MTLOrigin(),sourceSize:MTLSize(width:w,height:h,depth:1),to:bf,destinationOffset:0,destinationBytesPerRow:w*4,destinationBytesPerImage:w*h*4); b.endEncoding() }
  let f=bf.contents().bindMemory(to:Float.self,capacity:w*h); for i in 0..<w*h { hmaxV=max(hmaxV,f[i]) }
  if args["--survey"] != nil { for cx in stride(from:0,to:1600,by:80){ var m:Float=0,s:Float=0; for z in 0..<h { let v=f[z*w+Int(Double(cx)/1600*Double(w))]; m=max(m,v); s+=v }; print("x",cx,"max",m,"mean",s/Float(h)) } } }
hmaxV+=1.5; base.sunDir.w=hmaxV
for y in stride(from:0,to:HR/2,by:256){ var yy=UInt32(y); go{ run($0,pL,[hT,lT],HR,256){ $0.setBytes(&base,length:MemoryLayout<U>.stride,index:0); $0.setBytes(&yy,length:4,index:1) } } }
for bounce in 0..<2 { for y in stride(from:0,to:HR/4,by:128){ var yy=SIMD2<UInt32>(UInt32(y),UInt32(bounce)); go{ run($0,pI,[hT,lT,gP,gT],HR/2,128){ $0.setBytes(&base,length:MemoryLayout<U>.stride,index:0); $0.setBytes(&yy,length:8,index:1) } } }; swap(&gT,&gP) }
let giT=gP
let nd=MTLTextureDescriptor(); nd.textureType = .type3D; nd.pixelFormat = .r16Float; nd.width=128; nd.height=128; nd.depth=128; nd.usage=[.shaderRead,.shaderWrite]; nd.storageMode = .private; let nT=dev.makeTexture(descriptor:nd)!
go{ let e=$0.makeComputeCommandEncoder()!; e.setComputePipelineState(pN); e.setTexture(nT,index:0); e.dispatchThreads(MTLSize(width:128,height:128,depth:128),threadsPerThreadgroup:MTLSize(width:8,height:8,depth:4)); e.endEncoding() }
print("bake",Date().timeIntervalSince(t0),"hmax",hmaxV)

// camera: exactly one terrain period along z per loop, with gentle periodic sway
func cam(_ ph:Double)->(SIMD4<Float>,Double){ let w=2*Double.pi*ph
  let x=camX+7*sin(w)+2.5*sin(2*w+0.7), y=camH+2.6*sin(w+1.1)+1.0*sin(2*w), z=camZ+LZ*ph
  let yaw=(yaw0+0.9*sin(w+0.4)) * .pi/180, pit=(pitch0+0.28*sin(w+2.0)) * .pi/180
  return (SIMD4(Float(x),Float(y),Float(z),Float(yaw)),pit) }

let NB=7; let hdr=tex(W,H,.rgba16Float), ldr=tex(W,H,.rgba16Float)
var dn:[MTLTexture]=[],up:[MTLTexture]=[]; do{ var w=W,h=H; for _ in 0..<NB { w=max(1,w/2);h=max(1,h/2); dn.append(tex(w,h,.rgba16Float)); up.append(tex(w,h,.rgba16Float)) } }
func encodeFrame(_ cb:MTLCommandBuffer,_ phase:Double,_ shutter:Double){
  var u=base; u.misc=SIMD4(Float(phase),Float(shutter),0,Float(expo)); u.camDir=SIMD4(Float(D("haze",1)),0,Float(tan(fov * .pi/360)),Float(W)/Float(H))
  let a=cam(phase),b=cam(phase+shutter); var c:[SIMD4<Float>]=[a.0,b.0,SIMD4(Float(a.1),Float(b.1),0,0)]
  let bands=max(1,W*H*spp/(1<<24)); let bh=((H/bands+8)/8)*8; for y in stride(from:0,to:H,by:bh){ var yy=UInt32(y); run(cb,pR,[hT,lT,giT,hdr,nT],W,min(bh,H-y)){ $0.setBytes(&u,length:MemoryLayout<U>.stride,index:0); $0.setBytes(&c,length:48,index:1); $0.setBytes(&yy,length:4,index:2) } }
  var src=hdr; for i in 0..<NB { run(cb,pD,[src,dn[i]],dn[i].width,dn[i].height); src=dn[i] }
  var lo=dn[NB-1]; for i in stride(from:NB-2,through:0,by:-1){ run(cb,pU,[lo,dn[i],up[i]],up[i].width,up[i].height); lo=up[i] }
  run(cb,pG,[hdr,lo,ldr],W,H){ $0.setBytes(&u,length:MemoryLayout<U>.stride,index:0) } }
let shutter=0.5/(dur*Double(fps))

if let out=args["--png"] { for (k,ps) in (args["--phases"] ?? "0").split(separator:",").enumerated(){
  let t=Date(); let cb=q.makeCommandBuffer()!; encodeFrame(cb,Double(ps)!,shutter)
  let bpr=W*8; let buf=dev.makeBuffer(length:bpr*H,options:.storageModeShared)!; let b=cb.makeBlitCommandEncoder()!
  b.copy(from:ldr,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(),sourceSize:MTLSize(width:W,height:H,depth:1),to:buf,destinationOffset:0,destinationBytesPerRow:bpr,destinationBytesPerImage:bpr*H); b.endEncoding(); cb.commit(); cb.waitUntilCompleted(); if let e=cb.error{print(e)}
  print("frame",ps,"gpu",cb.gpuEndTime-cb.gpuStartTime,"wall",Date().timeIntervalSince(t))
  let f=buf.contents().bindMemory(to:Float16.self,capacity:W*H*4); var o=[UInt16](repeating:65535,count:W*H*4); for i in 0..<W*H*4 where i%4 != 3 { o[i]=UInt16(max(0,min(1,Float(f[i])))*65535) }
  let cs=CGColorSpace(name:CGColorSpace.displayP3)!; let data=o.withUnsafeBytes{Data($0)} as CFData
  let img=CGImage(width:W,height:H,bitsPerComponent:16,bitsPerPixel:64,bytesPerRow:bpr,space:cs,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue|CGBitmapInfo.byteOrder16Little.rawValue),provider:CGDataProvider(data:data)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
  let path=out.replacingOccurrences(of:"%",with:"\(k)"); let d=CGImageDestinationCreateWithURL(URL(fileURLWithPath:path) as CFURL,(path.hasSuffix("heic") ? UTType.heic:UTType.png).identifier as CFString,1,nil)!; CGImageDestinationAddImage(d,img,[kCGImageDestinationLossyCompressionQuality:0.95] as CFDictionary); CGImageDestinationFinalize(d) }
  exit(0) }

// ---- video: 10-bit HEVC, Display P3
let N=Int(dur*Double(fps)); let from=0,to=Int(D("frames",Double(N)))
let url=URL(fileURLWithPath:args["--out"]!); try? FileManager.default.removeItem(at:url)
let wr=try! AVAssetWriter(outputURL:url,fileType:.mov); wr.shouldOptimizeForNetworkUse=true
let set:[String:Any]=[AVVideoCodecKey:AVVideoCodecType.hevc,AVVideoWidthKey:W,AVVideoHeightKey:H,
 AVVideoColorPropertiesKey:[AVVideoColorPrimariesKey:AVVideoColorPrimaries_P3_D65,AVVideoTransferFunctionKey:AVVideoTransferFunction_IEC_sRGB,AVVideoYCbCrMatrixKey:AVVideoYCbCrMatrix_ITU_R_709_2],
 AVVideoCompressionPropertiesKey:[AVVideoQualityKey:D("q",0.8),AVVideoProfileLevelKey:kVTProfileLevel_HEVC_Main10_AutoLevel as String,AVVideoExpectedSourceFrameRateKey:fps,AVVideoMaxKeyFrameIntervalKey:fps*5,"BaseLayerFrameRate":15.0,AVVideoAllowFrameReorderingKey:true]]
let inp=AVAssetWriterInput(mediaType:.video,outputSettings:set); inp.expectsMediaDataInRealTime=false; inp.mediaTimeScale=CMTimeScale(fps*100)
let ad=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:inp,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,kCVPixelBufferWidthKey as String:W,kCVPixelBufferHeightKey as String:H,kCVPixelBufferMetalCompatibilityKey as String:true,kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]])
wr.add(inp); guard wr.startWriting() else { print(wr.error!); exit(1) }; wr.startSession(atSourceTime:.zero)
var tc:CVMetalTextureCache?; CVMetalTextureCacheCreate(nil,nil,dev,[kCVMetalTextureUsage as String:NSNumber(value:MTLTextureUsage([.shaderRead,.shaderWrite]).rawValue)] as CFDictionary,&tc)
var pend:[(MTLCommandBuffer,CVPixelBuffer,[CVMetalTexture],Int)]=[]; let t1=Date()
func flush(){ let (cb,pb,_,i)=pend.removeFirst(); cb.waitUntilCompleted(); if let e=cb.error{print("GPU",e);exit(1)}
  while !inp.isReadyForMoreMediaData { usleep(1500) }
  if !ad.append(pb,withPresentationTime:CMTime(value:CMTimeValue(i*100),timescale:CMTimeScale(fps*100))) { print("append",wr.error as Any); exit(1) }
  if (i+1)%(fps*2)==0||i==to-1 { let el=Date().timeIntervalSince(t1); print(String(format:"%d/%d  %.3fs/frame  left %.1f min",i+1,to,el/Double(i+1),el/Double(i+1)*Double(to-i-1)/60)) } }
for i in from..<to { autoreleasepool{ var pb:CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil,ad.pixelBufferPool!,&pb); var y:CVMetalTexture?,c:CVMetalTexture?
  CVMetalTextureCacheCreateTextureFromImage(nil,tc!,pb!,nil,.r16Unorm,W,H,0,&y); CVMetalTextureCacheCreateTextureFromImage(nil,tc!,pb!,nil,.rg16Unorm,W/2,H/2,1,&c)
  let cb=q.makeCommandBuffer()!; encodeFrame(cb,Double(i)/Double(N),shutter); run(cb,pY,[ldr,CVMetalTextureGetTexture(y!)!,CVMetalTextureGetTexture(c!)!],W/2,H/2){ $0.setBytes(&base,length:MemoryLayout<U>.stride,index:0) }
  cb.commit(); pend.append((cb,pb!,[y!,c!],i)); if pend.count>=3 { flush() } } }
while !pend.isEmpty { flush() }
inp.markAsFinished(); let sm=DispatchSemaphore(value:0); wr.finishWriting{ sm.signal() }; sm.wait(); print(wr.status == .completed ? "done \(url.path)":"FAILED \(String(describing:wr.error))")
