// Re-encode with HEVC temporal layers, the structure macOS needs to ease a video wallpaper to a stop.
import AVFoundation
import VideoToolbox
let a=CommandLine.arguments; let src=AVURLAsset(url:URL(fileURLWithPath:a[1])), out=URL(fileURLWithPath:a[2]); let layers=Int(a[3])!, base=Double(a[4])!, q=Double(a[5])!, mode=a[6]
try? FileManager.default.removeItem(at:out); let sm=DispatchSemaphore(value:0)
Task { let t=try await src.loadTracks(withMediaType:.video)[0]; let sz=try await t.load(.naturalSize); let fps=Int(try await t.load(.nominalFrameRate).rounded())
  let rd=try AVAssetReader(asset:src); let ro=AVAssetReaderTrackOutput(track:t,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]]); ro.alwaysCopiesSampleData=false; rd.add(ro); rd.startReading()
  var cp:[String:Any]=[AVVideoQualityKey:q,AVVideoProfileLevelKey:kVTProfileLevel_HEVC_Main10_AutoLevel as String,AVVideoExpectedSourceFrameRateKey:fps,AVVideoMaxKeyFrameIntervalKey:fps*5,AVVideoAllowFrameReorderingKey:true]
  if mode.contains("b") { cp["BaseLayerFrameRate"]=base }; if mode.contains("n") { cp["NumberOfTemporalLayers"]=layers }
  let wr=try AVAssetWriter(outputURL:out,fileType:.mov); wr.shouldOptimizeForNetworkUse=true
  let inp=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.hevc,AVVideoWidthKey:Int(sz.width),AVVideoHeightKey:Int(sz.height),AVVideoColorPropertiesKey:[AVVideoColorPrimariesKey:AVVideoColorPrimaries_P3_D65,AVVideoTransferFunctionKey:AVVideoTransferFunction_IEC_sRGB,AVVideoYCbCrMatrixKey:AVVideoYCbCrMatrix_ITU_R_709_2],AVVideoCompressionPropertiesKey:cp])
  inp.expectsMediaDataInRealTime=false; inp.mediaTimeScale=240000; wr.add(inp); guard wr.startWriting() else { print("start",wr.error as Any); exit(1) }; wr.startSession(atSourceTime:.zero)
  var n=0; while let s=ro.copyNextSampleBuffer() { while !inp.isReadyForMoreMediaData { usleep(1000) }; if !inp.append(s) { print("append",wr.error as Any); exit(1) }; n+=1 }
  inp.markAsFinished(); await wr.finishWriting(); print(mode,wr.status == .completed ? "ok":"FAILED \(String(describing:wr.error))",n,"frames"); sm.signal() }
sm.wait()
