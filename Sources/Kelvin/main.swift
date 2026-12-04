// Kelvin: a webcam editor that publishes its picture as a virtual camera.
//
//   physical camera ─▶ CaptureEngine ─▶ FrameRenderer (framing + adjustments, GPU)
//                                            ├─▶ preview in the window
//                                            └─▶ VirtualCameraOutput ─▶ camera extension ─▶ any video app
//
// Command-line tools (snapshots, camera listings) run here and exit before the UI starts.

CommandLineTool.runIfRequested()
KelvinApp.main()
