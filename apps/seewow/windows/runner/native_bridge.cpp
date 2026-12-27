#include "native_bridge.h"

#include <windows.h>
#include <wincrypt.h>
#include <objbase.h>
#include <mmdeviceapi.h>
#include <propidl.h>
#include <wrl/client.h>

#include <flutter/encodable_value.h>
#include <flutter/method_call.h>
#include <flutter/method_channel.h>
#include <flutter/method_result.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace {

constexpr uint8_t kSecretsMagic[4] = {'S', 'W', 'D', 'P'};
constexpr size_t kMaxSecretsBytes = 4 * 1024 * 1024;
constexpr DWORD kMaxPathChars = 32768;
const unsigned char kSecretsEntropy[] = "SeeWow.secrets.v1";

constexpr DWORD kFormFactorSpeakers = 1;
constexpr DWORD kFormFactorHeadphones = 3;
constexpr DWORD kFormFactorHeadset = 5;

// {1da5d803-d492-4edd-8c23-e0c0ffee7f0e}, 0 — PKEY_AudioEndpoint_FormFactor.
// 本地定义属性键，避免不同 Windows SDK / 链接库对 PKEY 导出位置的差异。
constexpr PROPERTYKEY kAudioEndpointFormFactor = {
    {0x1da5d803, 0xd492, 0x4edd,
     {0x8c, 0x23, 0xe0, 0xc0, 0xff, 0xee, 0x7f, 0x0e}},
    0};

std::wstring SecretsFilePath() {
  wchar_t buffer[kMaxPathChars];
  DWORD length = GetEnvironmentVariableW(L"APPDATA", buffer, kMaxPathChars);
  if (length == 0 || length >= kMaxPathChars) {
    length = GetEnvironmentVariableW(L"LOCALAPPDATA", buffer, kMaxPathChars);
  }
  if (length == 0 || length >= kMaxPathChars) return {};
  std::wstring directory(buffer, length);
  directory += L"\\SeeWow";
  CreateDirectoryW(directory.c_str(), nullptr);
  return directory + L"\\secrets.dpapi";
}

bool ReadAllBytes(const std::wstring& path, std::vector<uint8_t>* out) {
  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                            nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL,
                            nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size;
  if (!GetFileSizeEx(file, &size) || size.QuadPart <= 0 ||
      size.QuadPart > static_cast<LONGLONG>(kMaxSecretsBytes)) {
    CloseHandle(file);
    return false;
  }
  out->resize(static_cast<size_t>(size.QuadPart));
  size_t total = 0;
  while (total < out->size()) {
    const DWORD chunk = static_cast<DWORD>(
        std::min<size_t>(out->size() - total, size_t{1} << 20));
    DWORD read_bytes = 0;
    if (!ReadFile(file, out->data() + total, chunk, &read_bytes, nullptr) ||
        read_bytes == 0) {
      CloseHandle(file);
      return false;
    }
    total += read_bytes;
  }
  CloseHandle(file);
  return true;
}

bool WriteAllBytes(const std::wstring& path, const std::vector<uint8_t>& data) {
  if (data.size() > kMaxSecretsBytes) return false;
  HANDLE file = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                            CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  const BOOL ok = WriteFile(file, data.data(),
                            static_cast<DWORD>(data.size()), &written,
                            nullptr);
  CloseHandle(file);
  return ok && static_cast<size_t>(written) == data.size();
}

bool ProtectBytes(const std::vector<uint8_t>& plain,
                  std::vector<uint8_t>* cipher) {
  DATA_BLOB input;
  input.cbData = static_cast<DWORD>(plain.size());
  input.pbData = const_cast<BYTE*>(plain.data());
  DATA_BLOB entropy;
  entropy.cbData = static_cast<DWORD>(sizeof(kSecretsEntropy) - 1);
  entropy.pbData = const_cast<BYTE*>(kSecretsEntropy);
  DATA_BLOB output = {};
  if (!CryptProtectData(&input, L"SeeWow credentials", &entropy, nullptr,
                        nullptr, CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  cipher->assign(output.pbData, output.pbData + output.cbData);
  LocalFree(output.pbData);
  return true;
}

bool UnprotectBytes(const std::vector<uint8_t>& cipher,
                    std::vector<uint8_t>* plain) {
  DATA_BLOB input;
  input.cbData = static_cast<DWORD>(cipher.size());
  input.pbData = const_cast<BYTE*>(cipher.data());
  DATA_BLOB entropy;
  entropy.cbData = static_cast<DWORD>(sizeof(kSecretsEntropy) - 1);
  entropy.pbData = const_cast<BYTE*>(kSecretsEntropy);
  DATA_BLOB output = {};
  if (!CryptUnprotectData(&input, nullptr, &entropy, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  plain->assign(output.pbData, output.pbData + output.cbData);
  LocalFree(output.pbData);
  return true;
}

void AppendU32(std::vector<uint8_t>* out, uint32_t value) {
  out->push_back(static_cast<uint8_t>(value & 0xFF));
  out->push_back(static_cast<uint8_t>((value >> 8) & 0xFF));
  out->push_back(static_cast<uint8_t>((value >> 16) & 0xFF));
  out->push_back(static_cast<uint8_t>((value >> 24) & 0xFF));
}

bool ReadU32(const std::vector<uint8_t>& data, size_t* offset, uint32_t* out) {
  if (*offset > data.size() || data.size() - *offset < 4) return false;
  const size_t start = *offset;
  *out = static_cast<uint32_t>(data[start]) |
         (static_cast<uint32_t>(data[start + 1]) << 8) |
         (static_cast<uint32_t>(data[start + 2]) << 16) |
         (static_cast<uint32_t>(data[start + 3]) << 24);
  *offset = start + 4;
  return true;
}

std::vector<uint8_t> SerializeSecrets(
    const std::map<std::string, std::string>& secrets) {
  std::vector<uint8_t> out(kSecretsMagic,
                           kSecretsMagic + sizeof(kSecretsMagic));
  AppendU32(&out, static_cast<uint32_t>(secrets.size()));
  for (const auto& entry : secrets) {
    AppendU32(&out, static_cast<uint32_t>(entry.first.size()));
    out.insert(out.end(), entry.first.begin(), entry.first.end());
    AppendU32(&out, static_cast<uint32_t>(entry.second.size()));
    out.insert(out.end(), entry.second.begin(), entry.second.end());
  }
  return out;
}

bool DeserializeSecrets(const std::vector<uint8_t>& data,
                        std::map<std::string, std::string>* secrets) {
  if (data.size() < sizeof(kSecretsMagic) ||
      !std::equal(kSecretsMagic, kSecretsMagic + sizeof(kSecretsMagic),
                  data.begin())) {
    return false;
  }
  size_t offset = sizeof(kSecretsMagic);
  uint32_t count = 0;
  if (!ReadU32(data, &offset, &count) || count > 100000u) return false;
  std::map<std::string, std::string> parsed;
  for (uint32_t i = 0; i < count; ++i) {
    uint32_t key_length = 0;
    if (!ReadU32(data, &offset, &key_length) ||
        key_length > data.size() - offset) {
      return false;
    }
    std::string key(reinterpret_cast<const char*>(data.data() + offset),
                    key_length);
    offset += key_length;
    uint32_t value_length = 0;
    if (!ReadU32(data, &offset, &value_length) ||
        value_length > data.size() - offset) {
      return false;
    }
    std::string value(reinterpret_cast<const char*>(data.data() + offset),
                      value_length);
    offset += value_length;
    parsed[std::move(key)] = std::move(value);
  }
  *secrets = std::move(parsed);
  return true;
}

void LoadSecrets(std::map<std::string, std::string>* secrets) {
  secrets->clear();
  const std::wstring path = SecretsFilePath();
  if (path.empty()) return;
  std::vector<uint8_t> cipher;
  if (!ReadAllBytes(path, &cipher)) return;
  std::vector<uint8_t> plain;
  if (!UnprotectBytes(cipher, &plain)) return;
  DeserializeSecrets(plain, secrets);
}

bool SaveSecrets(const std::map<std::string, std::string>& secrets) {
  const std::wstring path = SecretsFilePath();
  if (path.empty()) return false;
  const std::vector<uint8_t> plain = SerializeSecrets(secrets);
  std::vector<uint8_t> cipher;
  if (!ProtectBytes(plain, &cipher)) return false;
  const std::wstring temporary = path + L".tmp";
  if (!WriteAllBytes(temporary, cipher)) return false;
  if (!MoveFileExW(temporary.c_str(), path.c_str(),
                   MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    DeleteFileW(temporary.c_str());
    return false;
  }
  return true;
}

std::string GetStringArg(const flutter::EncodableMap& args, const char* key) {
  const auto it = args.find(flutter::EncodableValue(std::string(key)));
  if (it == args.end()) return {};
  const auto* value = std::get_if<std::string>(&it->second);
  return value != nullptr ? *value : std::string();
}

const flutter::EncodableMap* GetArgs(
    const flutter::MethodCall<flutter::EncodableValue>& call) {
  const auto* arguments = call.arguments();
  return arguments == nullptr
             ? nullptr
             : std::get_if<flutter::EncodableMap>(arguments);
}

std::string WideToUtf8(const wchar_t* wide) {
  if (wide == nullptr || wide[0] == L'\0') return {};
  const int size =
      WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1) return {};
  std::string out(static_cast<size_t>(size - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide, -1, out.data(), size - 1, nullptr,
                      nullptr);
  return out;
}

struct RouteInfo {
  std::string route = "unknown";
  std::string token = "unknown";
};

flutter::EncodableMap RouteToMap(const RouteInfo& info) {
  return flutter::EncodableMap{
      {flutter::EncodableValue("route"), flutter::EncodableValue(info.route)},
      {flutter::EncodableValue("token"), flutter::EncodableValue(info.token)},
  };
}

class AudioRouteNotificationClient final : public IMMNotificationClient {
 public:
  explicit AudioRouteNotificationClient(HWND window) : window_(window) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppv_object) override {
    if (ppv_object == nullptr) return E_POINTER;
    if (riid == __uuidof(IUnknown) || riid == __uuidof(IMMNotificationClient)) {
      *ppv_object = static_cast<IMMNotificationClient*>(this);
      AddRef();
      return S_OK;
    }
    *ppv_object = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(InterlockedIncrement(&ref_count_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    return static_cast<ULONG>(InterlockedDecrement(&ref_count_));
  }

  HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow flow, ERole role,
                                                   LPCWSTR) override {
    if (flow == eRender && (role == eConsole || role == eMultimedia)) Notify();
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { return S_OK; }

  HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { return S_OK; }

  HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override {
    Notify();
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(
      LPCWSTR, const PROPERTYKEY) override {
    return S_OK;
  }

 private:
  void Notify() {
    if (window_ != nullptr) {
      PostMessageW(window_, WindowsNativeBridge::kAudioRouteChangedMessage, 0,
                   0);
    }
  }

  LONG ref_count_ = 1;
  HWND window_;
};

}  // namespace

struct WindowsNativeBridge::Impl {
  Impl(flutter::BinaryMessenger* messenger, HWND window) : window_(window) {
    CreateEnumerator();

    native_channel_ =
        std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
            messenger, "seewow/native",
            &flutter::StandardMethodCodec::GetInstance());
    native_channel_->SetMethodCallHandler(
        [this](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) { HandleNativeCall(call, std::move(result)); });

    playback_channel_ =
        std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
            messenger, "seewow/playback",
            &flutter::StandardMethodCodec::GetInstance());
    playback_channel_->SetMethodCallHandler(
        [this](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) { HandlePlaybackCall(call, std::move(result)); });
  }

  ~Impl() {
    if (enumerator_ && notification_client_) {
      enumerator_->UnregisterEndpointNotificationCallback(
          notification_client_.get());
    }
    notification_client_.reset();
    if (native_channel_) native_channel_->SetMethodCallHandler(nullptr);
    if (playback_channel_) playback_channel_->SetMethodCallHandler(nullptr);
    playback_channel_.reset();
    native_channel_.reset();
    enumerator_.Reset();
  }

  void CreateEnumerator() {
    Microsoft::WRL::ComPtr<IMMDeviceEnumerator> enumerator;
    const HRESULT hr = CoCreateInstance(
        __uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
        __uuidof(IMMDeviceEnumerator),
        reinterpret_cast<void**>(enumerator.GetAddressOf()));
    if (FAILED(hr) || !enumerator) return;
    enumerator_ = enumerator;
    notification_client_ =
        std::make_unique<AudioRouteNotificationClient>(window_);
    enumerator_->RegisterEndpointNotificationCallback(
        notification_client_.get());
  }

  RouteInfo QueryRoute() {
    RouteInfo info;
    if (!enumerator_) return info;

    Microsoft::WRL::ComPtr<IMMDevice> device;
    if (FAILED(enumerator_->GetDefaultAudioEndpoint(eRender, eConsole,
                                                    device.GetAddressOf())) ||
        !device) {
      return info;
    }

    std::string device_id = "unknown";
    LPWSTR raw_id = nullptr;
    if (SUCCEEDED(device->GetId(&raw_id)) && raw_id != nullptr) {
      device_id = WideToUtf8(raw_id);
      CoTaskMemFree(raw_id);
    }

    DWORD form_factor = 0;
    Microsoft::WRL::ComPtr<IPropertyStore> store;
    if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, store.GetAddressOf())) &&
        store) {
      PROPVARIANT value = {};
      if (SUCCEEDED(store->GetValue(kAudioEndpointFormFactor, &value)) &&
          value.vt == VT_UI4) {
        form_factor = static_cast<DWORD>(value.ulVal);
      }
      PropVariantClear(&value);
    }

    info.token = device_id + ":" + std::to_string(form_factor);
    if (form_factor == kFormFactorHeadphones ||
        form_factor == kFormFactorHeadset) {
      info.route = "headphones";
    } else if (form_factor == kFormFactorSpeakers) {
      info.route = "speaker";
    }
    return info;
  }

  void EmitRouteIfChanged() {
    const RouteInfo info = QueryRoute();
    if (info.token == last_token_) return;
    last_token_ = info.token;
    if (!playback_channel_) return;
    playback_channel_->InvokeMethod(
        "audio.routeChanged",
        std::make_unique<flutter::EncodableValue>(RouteToMap(info)));
  }

  void HandleNativeCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    const std::string& method = call.method_name();
    const flutter::EncodableMap* args = GetArgs(call);
    const std::string key = args != nullptr ? GetStringArg(*args, "key") : "";

    if (method == "secret.read") {
      if (key.empty()) {
        result->Success();
        return;
      }
      std::map<std::string, std::string> secrets;
      LoadSecrets(&secrets);
      const auto it = secrets.find(key);
      if (it == secrets.end()) {
        result->Success();
      } else {
        result->Success(flutter::EncodableValue(it->second));
      }
      return;
    }
    if (method == "secret.write") {
      if (key.empty()) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      const std::string value =
          args != nullptr ? GetStringArg(*args, "value") : "";
      std::map<std::string, std::string> secrets;
      LoadSecrets(&secrets);
      secrets[key] = value;
      result->Success(flutter::EncodableValue(SaveSecrets(secrets)));
      return;
    }
    if (method == "secret.delete") {
      if (key.empty()) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      std::map<std::string, std::string> secrets;
      LoadSecrets(&secrets);
      const bool removed = secrets.erase(key) > 0;
      result->Success(
          flutter::EncodableValue(!removed || SaveSecrets(secrets)));
      return;
    }
    result->NotImplemented();
  }

  void HandlePlaybackCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    const std::string& method = call.method_name();
    if (method == "audio.route") {
      const RouteInfo info = QueryRoute();
      last_token_ = info.token;
      result->Success(flutter::EncodableValue(RouteToMap(info)));
      return;
    }
    if (method == "audio.volume") {
      // libmpv owns the audio device on desktop; the route check above still
      // protects iOS/Android system PiP paths.
      result->Success(flutter::EncodableValue(true));
      return;
    }
    result->NotImplemented();
  }

  HWND window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      native_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      playback_channel_;
  Microsoft::WRL::ComPtr<IMMDeviceEnumerator> enumerator_;
  std::unique_ptr<AudioRouteNotificationClient> notification_client_;
  std::string last_token_;
};

WindowsNativeBridge::WindowsNativeBridge(flutter::BinaryMessenger* messenger,
                                         HWND window)
    : impl_(std::make_unique<Impl>(messenger, window)) {}

WindowsNativeBridge::~WindowsNativeBridge() = default;

bool WindowsNativeBridge::HandleWindowMessage(UINT message) {
  if (message != kAudioRouteChangedMessage) return false;
  if (impl_) impl_->EmitRouteIfChanged();
  return true;
}
