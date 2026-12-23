// Joins rendered pieces and encodes them in one pass as 10-bit HEVC with temporal layers,
// the structure macOS needs to ease a video wallpaper to a stop.
//   ./finish out.mov 60 piece1.mov piece2.mov ...      (60 = average Mbit/s)
// Also works on a video of your own: ./finish fixed.mov 60 original.mov
// Run marks.py on the result afterwards, or the end of the slowdown will stutter.
import AVFoundation
import VideoToolbox
let a=CommandLine.arguments; guard a.count>3, let mbps=Double(a[2]) else { print("usage: finish out.mov mbps in1.mov [in2.mov ...]"); exit(1) }
let out=URL(fileURLWithPath:a[1]), ins=a[3...].map{ AVURLAsset(url:URL(fileURLWithPath:$0)) }; try? FileManager.default.removeItem(at:out); let sm=DispatchSemaphore(value:0)
Task { do { let t0=try await ins[0].loadTracks(withMediaType:.video)[0]; let sz=try await t0.load(.naturalSize), fps=Int(try await t0.load(.nominalFrameRate).rounded())
  let wr=try AVAssetWriter(outputURL:out,fileType:.mov); wr.shouldOptimizeForNetworkUse=true
  let cp:[String:Any]=[AVVideoAverageBitRateKey:mbps*1e6,AVVideoProfileLevelKey:kVTProfileLevel_HEVC_Main10_AutoLevel as String,AVVideoExpectedSourceFrameRateKey:fps,AVVideoMaxKeyFrameIntervalKey:fps*5,AVVideoAllowFrameReorderingKey:true,"BaseLayerFrameRate":15.0]
  let inp=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.hevc,AVVideoWidthKey:Int(sz.width),AVVideoHeightKey:Int(sz.height),AVVideoColorPropertiesKey:[AVVideoColorPrimariesKey:AVVideoColorPrimaries_P3_D65,AVVideoTransferFunctionKey:AVVideoTransferFunction_IEC_sRGB,AVVideoYCbCrMatrixKey:AVVideoYCbCrMatrix_ITU_R_709_2],AVVideoCompressionPropertiesKey:cp])
  inp.expectsMediaDataInRealTime=false; inp.mediaTimeScale=240000; let ad=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:inp,sourcePixelBufferAttributes:nil); wr.add(inp); guard wr.startWriting() else { throw wr.error! }; wr.startSession(atSourceTime:.zero)
  var n=0; let step=CMTimeValue(240000/fps)
  for f in ins { let t=try await f.loadTracks(withMediaType:.video)[0], rd=try AVAssetReader(asset:f); let ro=AVAssetReaderTrackOutput(track:t,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]]); ro.alwaysCopiesSampleData=false; rd.add(ro); rd.startReading(); var k=0
    while let s=ro.copyNextSampleBuffer() { guard let pb=CMSampleBufferGetImageBuffer(s) else { continue }; while !inp.isReadyForMoreMediaData { usleep(1000) }; if !ad.append(pb,withPresentationTime:CMTime(value:CMTimeValue(n)*step,timescale:240000)) { throw wr.error! }; n+=1; k+=1 }
    if rd.status != .completed { throw rd.error! }; print(f.url.lastPathComponent,k,"frames") }
  inp.markAsFinished(); wr.endSession(atSourceTime:CMTime(value:CMTimeValue(n)*step,timescale:240000)); await wr.finishWriting(); guard wr.status == .completed else { throw wr.error! }
  print("wrote \(a[1]): \(n) frames, \(Double(n)/Double(fps)) s") } catch { print("FAILED",error); exit(1) }; sm.signal() }
sm.wait()
