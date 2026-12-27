#ifndef RUNNER_NATIVE_BRIDGE_H_
#define RUNNER_NATIVE_BRIDGE_H_

#include <windows.h>

#include <memory>

namespace flutter {
class BinaryMessenger;
}

// Native capabilities that the Dart layer reaches through MethodChannels:
// - seewow/native: DPAPI-encrypted credential storage (secret.read/write/delete)
// - seewow/playback: default audio output route detection (audio.route)
class WindowsNativeBridge {
 public:
  // Posted by the COM endpoint notification client when the default render
  // device may have changed; handled on the UI thread in FlutterWindow.
  static constexpr UINT kAudioRouteChangedMessage = WM_APP + 0x51;

  WindowsNativeBridge(flutter::BinaryMessenger* messenger, HWND window);
  ~WindowsNativeBridge();

  WindowsNativeBridge(const WindowsNativeBridge&) = delete;
  WindowsNativeBridge& operator=(const WindowsNativeBridge&) = delete;

  // Returns true when |message| was consumed.
  bool HandleWindowMessage(UINT message);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_NATIVE_BRIDGE_H_
