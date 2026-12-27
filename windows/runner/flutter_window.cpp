#include "flutter_window.h"

#include <optional>
#include <wincrypt.h>
#include <dpapi.h>
#include <chrono>
#include "resource.h"
#include <shellapi.h>
#include <commdlg.h>
#include <shobjidl.h>
#include <wrl/client.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include "utils.h"

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

namespace {
constexpr UINT kTray = WM_APP + 94;
constexpr UINT_PTR kAlertTimer = 408;
const UINT kShellRestart = RegisterWindowMessageW(L"TaskbarCreated");
std::wstring WideText(const std::string& text) {
  int size = MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
  if (size <= 1) return {};
  std::wstring out(size, 0);
  MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, out.data(), size);
  out.pop_back();
  return out;
}
NOTIFYICONDATAW TrayData(HWND window) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = 8;
  return data;
}
}

bool FlutterWindow::ToggleTray(bool enabled) {
  if (tray_ == enabled) return true;
  auto data = TrayData(GetHandle());
  if (enabled) {
    data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    data.uCallbackMessage = kTray;
    data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
    wcscpy_s(data.szTip, L"\u5e8f  \u00b7  \u70b9\u51fb\u6253\u5f00");
    if (!Shell_NotifyIconW(NIM_ADD, &data)) return false;
  } else {
    Shell_NotifyIconW(NIM_DELETE, &data);
    KillTimer(GetHandle(), kAlertTimer);
  }
  tray_ = enabled;
  return true;
}

bool FlutterWindow::ShowNotice(const Notice& note) {
  auto data = TrayData(GetHandle());
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_INFO;
  wcsncpy_s(data.szInfoTitle, note.title.c_str(), _TRUNCATE);
  wcsncpy_s(data.szInfo, note.body.c_str(), _TRUNCATE);
  return Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE;
}

void FlutterWindow::DispatchDue() {
  const auto now = std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::system_clock::now().time_since_epoch()).count();
  while (!alerts_.empty() && alerts_.front().due <= now) {
    if (now - alerts_.front().due < 900000) ShowNotice(alerts_.front());
    alerts_.pop_front();
  }
  if (alerts_.empty()) KillTimer(GetHandle(), kAlertTimer);
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  flutter::MethodChannel<flutter::EncodableValue> picker(
      flutter_controller_->engine()->messenger(), "xu/backup",
      &flutter::StandardMethodCodec::GetInstance());
  picker.SetMethodCallHandler([this](const auto& call, auto result) {
    auto op = call.method_name();
    if (op == "agentShow") {
      ShowWindow(GetHandle(), SW_RESTORE);
      SetForegroundWindow(GetHandle());
      result->Success();
      return;
    }
    if (op == "seal" || op == "unseal") {
      const auto& bytes = std::get<std::vector<uint8_t>>(*call.arguments());
      DATA_BLOB src{static_cast<DWORD>(bytes.size()), const_cast<BYTE*>(bytes.data())};
      DATA_BLOB dst{};
      BOOL ok = op == "seal"
          ? CryptProtectData(&src, nullptr, nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &dst)
          : CryptUnprotectData(&src, nullptr, nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &dst);
      if (!ok) {
        result->Error("vault", "Local key unavailable");
        return;
      }
      result->Success(flutter::EncodableValue(std::vector<uint8_t>(dst.pbData, dst.pbData + dst.cbData)));
      SecureZeroMemory(dst.pbData, dst.cbData);
      LocalFree(dst.pbData);
      return;
    }
    if (op == "alerts") {
      const auto& args = std::get<flutter::EncodableList>(*call.arguments());
      const bool enabled = std::get<bool>(args.at(0));
      alerts_.clear();
      if (!ToggleTray(enabled)) {
        result->Error("tray", "Tray unavailable");
        return;
      }
      for (size_t i = 1; enabled && i < args.size(); ++i) {
        const auto& row = std::get<flutter::EncodableList>(args[i]);
        alerts_.push_back({row[0].LongValue(), WideText(std::get<std::string>(row[1])),
                           WideText(std::get<std::string>(row[2]))});
      }
      if (alerts_.empty()) {
        KillTimer(GetHandle(), kAlertTimer);
      } else if (!SetTimer(GetHandle(), kAlertTimer, 1000, nullptr)) {
        result->Error("timer", "Timer unavailable");
        return;
      }
      result->Success(flutter::EncodableValue(true));
      return;
    }
    if (op == "trayHide") {
      if (tray_) ShowWindow(GetHandle(), SW_HIDE);
      result->Success(flutter::EncodableValue(tray_));
      return;
    }
    if (op == "alertTest") {
      result->Success(flutter::EncodableValue(tray_ && ShowNotice(
        {0, L"\u5e8f  \u00b7  \u6d4b\u8bd5\u63d0\u9192", L"\u672c\u673a\u901a\u77e5\u5df2\u9001\u8fbe"})));
      return;
    }
    const wchar_t* resource = nullptr;
    if (op == "resource0") resource = L"https://www.icourse163.org/";
    if (op == "resource1") resource = L"https://learnenglish.britishcouncil.org/free-resources/listening";
    if (op == "resource2") resource = L"https://ocw.mit.edu/";
    if (op == "resource3") resource = L"https://www.gutenberg.org/";
    if (resource) {
      auto code = ShellExecuteW(GetHandle(), L"open", resource, nullptr, nullptr, SW_SHOWNORMAL);
      result->Success(flutter::EncodableValue(reinterpret_cast<INT_PTR>(code) > 32));
      return;
    }
    if (op == "folder") {
      Microsoft::WRL::ComPtr<IFileOpenDialog> dialog;
      Microsoft::WRL::ComPtr<IShellItem> item;
      PWSTR dir = nullptr;
      HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                   CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
      if (SUCCEEDED(hr)) hr = dialog->SetOptions(FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR);
      if (SUCCEEDED(hr)) hr = dialog->Show(GetHandle());
      if (SUCCEEDED(hr)) hr = dialog->GetResult(&item);
      if (SUCCEEDED(hr)) hr = item->GetDisplayName(SIGDN_FILESYSPATH, &dir);
      if (SUCCEEDED(hr)) {
        result->Success(flutter::EncodableValue(Utf8FromUtf16(dir)));
        CoTaskMemFree(dir);
      } else if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
        result->Success();
      } else {
        result->Error("open", "Cannot open folder picker");
      }
      return;
    }
    const bool saving = op == "saveAttachment" || op == "save" || op == "selection" || op == "saveMd" || op == "exchange";
    if (op != "attachment" && op != "open" && op != "markdown" && !saving && op != "pdf") {
      result->NotImplemented();
      return;
    }
    std::vector<wchar_t> path(65536);
    OPENFILENAMEW options{};
    options.lStructSize = sizeof(options);
    options.hwndOwner = GetHandle();
    options.lpstrFilter = op == "markdown" ? L"Markdown\0*.md;*.markdown\0\0" : L"JSON (*.json)\0*.json\0\0";
    if (op == "pdf") options.lpstrFilter = L"PDF (*.pdf)\0*.pdf\0\0";
    if (op == "attachment" || op == "saveAttachment") options.lpstrFilter=L"Images / PDF\0*.png;*.jpg;*.jpeg;*.pdf\0\0";
    options.lpstrFile = path.data();
    options.nMaxFile = static_cast<DWORD>(path.size());
    options.Flags = OFN_EXPLORER | OFN_NOCHANGEDIR | OFN_PATHMUSTEXIST;
    if (saving) {
      options.lpstrDefExt = op == "saveMd" ? L"md" : L"json";
      if (op == "saveMd") options.lpstrFilter = L"Markdown (*.md)\0*.md\0\0";
      options.Flags |= OFN_OVERWRITEPROMPT;
      wcscpy_s(path.data(), path.size(), op == "saveMd" ? L"Xu-tasks.md" : op == "selection" ? L"Xu-tasks.json" : L"Xu-04.json");
      if(op=="saveAttachment"){
        const auto name=WideText(std::get<std::string>(*call.arguments()));
        wcscpy_s(path.data(),path.size(),name.c_str());
        options.lpstrDefExt=nullptr;
      }
      if (op == "exchange") {
        SYSTEMTIME t{};
        GetLocalTime(&t);
        swprintf_s(path.data(), path.size(), L"Xu-Windows-%04d%02d%02d-%02d%02d%02d.json",
          t.wYear,t.wMonth,t.wDay,t.wHour,t.wMinute,t.wSecond);
      }
    } else {
      options.Flags |= OFN_FILEMUSTEXIST;
      if (op == "markdown") options.Flags |= OFN_ALLOWMULTISELECT;
    }
    if (saving ? GetSaveFileNameW(&options) : GetOpenFileNameW(&options)) {
      if (op == "markdown") {
        flutter::EncodableList files;
        for (const wchar_t* p = path.data(); *p; p += wcslen(p) + 1) {
          files.emplace_back(Utf8FromUtf16(p));
        }
        result->Success(flutter::EncodableValue(files));
      } else {
        result->Success(flutter::EncodableValue(Utf8FromUtf16(path.data())));
      }
    } else if (CommDlgExtendedError()) {
      result->Error("open", "Cannot open file picker");
    } else {
      result->Success();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  ToggleTray(false);
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_DESTROY) ToggleTray(false);
  if (message == WM_TIMER && wparam == kAlertTimer) {
    DispatchDue();
    return 0;
  }
  if (message == kShellRestart && tray_) {
    tray_ = false;
    if (!ToggleTray(true)) ShowWindow(hwnd, SW_RESTORE);
  }
  if (message == kTray) {
    if (lparam == WM_RBUTTONUP) {
      HMENU menu = CreatePopupMenu();
      AppendMenuW(menu, MF_STRING, 1, L"\u6253\u5f00\u5e8f");
      AppendMenuW(menu, MF_STRING, 2, L"\u9000\u51fa");
      POINT cursor{};
      GetCursorPos(&cursor);
      SetForegroundWindow(hwnd);
      int cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, cursor.x,
                                cursor.y, 0, hwnd, nullptr);
      DestroyMenu(menu);
      if (cmd == 2) PostMessage(hwnd, WM_CLOSE, 0, 0);
      if (cmd != 1) return 0;
    } else if (lparam != WM_LBUTTONUP && lparam != NIN_BALLOONUSERCLICK) {
      return 0;
    }
    ShowWindow(hwnd, SW_RESTORE);
    SetForegroundWindow(hwnd);
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
