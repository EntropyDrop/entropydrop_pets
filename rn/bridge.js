// Run before the editor chooses a v1 transport. The Android WebView installs
// ReactNativeWebView when its React Native host supplies an onMessage handler.
window.VoxelPetAndroid = {
  postMessage(text) { window.ReactNativeWebView.postMessage(text) },
}
