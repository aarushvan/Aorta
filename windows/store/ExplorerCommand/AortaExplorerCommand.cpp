#include <windows.h>
#include <objbase.h>
#include <servprov.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <shobjidl.h>

#include <atomic>
#include <cstdint>
#include <cwchar>
#include <new>
#include <string>
#include <vector>

namespace {

// {2E7C2739-A1F2-41C7-B44E-5EA0F8F483AC}
constexpr GUID CLSID_AortaExplorerCommand = {
    0x2e7c2739, 0xa1f2, 0x41c7, { 0xb4, 0x4e, 0x5e, 0xa0, 0xf8, 0xf4, 0x83, 0xac }
};

constexpr size_t kMaxCommandLineChars = 32767;
constexpr wchar_t kMenuTitle[] = L"Open with Aorta";
constexpr wchar_t kMenuToolTip[] = L"Open selection in Aorta";

HMODULE g_module = nullptr;
std::atomic<LONG> g_objectCount{ 0 };

class SrwLockGuard {
public:
    explicit SrwLockGuard(SRWLOCK& lock) noexcept : m_lock(lock) {
        AcquireSRWLockExclusive(&m_lock);
    }
    ~SrwLockGuard() {
        ReleaseSRWLockExclusive(&m_lock);
    }
    SrwLockGuard(const SrwLockGuard&) = delete;
    SrwLockGuard& operator=(const SrwLockGuard&) = delete;

private:
    SRWLOCK& m_lock;
};

template <typename T>
class ComPtr {
public:
    ComPtr() noexcept = default;
    ~ComPtr() { Reset(); }

    ComPtr(const ComPtr&) = delete;
    ComPtr& operator=(const ComPtr&) = delete;

    T* Get() const noexcept { return m_ptr; }
    T* operator->() const noexcept { return m_ptr; }
    explicit operator bool() const noexcept { return m_ptr != nullptr; }

    T** Put() noexcept {
        Reset();
        return &m_ptr;
    }

    void Attach(T* ptr) noexcept {
        if (m_ptr != ptr) {
            Reset();
            m_ptr = ptr;
        }
    }

    void Reset() noexcept {
        if (m_ptr != nullptr) {
            m_ptr->Release();
            m_ptr = nullptr;
        }
    }

private:
    T* m_ptr = nullptr;
};

bool FileExists(const std::wstring& path) noexcept {
    const DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

bool GetModuleDirectory(std::wstring& outDir) {
    if (g_module == nullptr) {
        return false;
    }
    std::wstring path(MAX_PATH, L'\0');
    for (;;) {
        const DWORD copied = GetModuleFileNameW(g_module, path.data(), static_cast<DWORD>(path.size()));
        if (copied == 0) {
            return false;
        }
        if (copied < path.size()) {
            path.resize(copied);
            break;
        }
        if (path.size() >= kMaxCommandLineChars) {
            return false;
        }
        path.resize(path.size() * 2);
    }
    const size_t slash = path.find_last_of(L"\\/");
    if (slash == std::wstring::npos || slash == 0) {
        return false;
    }
    outDir.assign(path, 0, slash);
    return true;
}

std::wstring JoinPath(const std::wstring& dir, const wchar_t* leaf) {
    std::wstring result = dir;
    if (!result.empty() && result.back() != L'\\' && result.back() != L'/') {
        result.push_back(L'\\');
    }
    result.append(leaf);
    return result;
}

// Quote a single argument according to Windows CommandLineToArgvW / MSVCRT parsing rules.
void AppendQuotedWindowsArg(std::wstring& cmdLine, const std::wstring& arg) {
    if (!cmdLine.empty()) {
        cmdLine.push_back(L' ');
    }
    cmdLine.push_back(L'"');
    size_t backslashes = 0;
    for (wchar_t ch : arg) {
        if (ch == L'\\') {
            ++backslashes;
        } else if (ch == L'"') {
            cmdLine.append(backslashes * 2 + 1, L'\\');
            cmdLine.push_back(L'"');
            backslashes = 0;
        } else {
            if (backslashes > 0) {
                cmdLine.append(backslashes, L'\\');
                backslashes = 0;
            }
            cmdLine.push_back(ch);
        }
    }
    if (backslashes > 0) {
        cmdLine.append(backslashes * 2, L'\\');
    }
    cmdLine.push_back(L'"');
}

bool ContainsNull(const std::wstring& value) noexcept {
    return value.find(L'\0') != std::wstring::npos;
}

HRESULT BuildCommandLine(
    const std::wstring& exePath,
    const std::vector<std::wstring>& targets,
    std::wstring& outCmdLine) {
    if (exePath.empty() || ContainsNull(exePath) || targets.empty()) {
        return E_INVALIDARG;
    }

    std::wstring cmdLine;
    AppendQuotedWindowsArg(cmdLine, exePath);
    // End option parsing in Aorta so paths starting with '-' or ending in ':line' stay operands.
    cmdLine.append(L" --");
    size_t added = 0;
    for (const std::wstring& target : targets) {
        if (target.empty() || ContainsNull(target)) {
            continue;
        }
        AppendQuotedWindowsArg(cmdLine, target);
        ++added;
        if (cmdLine.size() >= kMaxCommandLineChars) {
            return HRESULT_FROM_WIN32(ERROR_FILENAME_EXCED_RANGE);
        }
    }
    if (added == 0) {
        return E_INVALIDARG;
    }
    outCmdLine = std::move(cmdLine);
    return S_OK;
}

bool TryGetFileSystemPath(IShellItem* item, std::wstring& outPath) {
    if (item == nullptr) {
        return false;
    }
    SFGAOF attrs = 0;
    if (FAILED(item->GetAttributes(SFGAO_FILESYSTEM, &attrs)) || (attrs & SFGAO_FILESYSTEM) == 0) {
        return false;
    }
    PWSTR raw = nullptr;
    if (FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &raw)) || raw == nullptr) {
        return false;
    }
    const size_t len = std::wcslen(raw);
    if (len == 0) {
        CoTaskMemFree(raw);
        return false;
    }
    outPath.assign(raw, len);
    CoTaskMemFree(raw);
    return true;
}

bool ContainsPath(const std::vector<std::wstring>& paths, const std::wstring& candidate) noexcept {
    for (const std::wstring& existing : paths) {
        if (_wcsicmp(existing.c_str(), candidate.c_str()) == 0) {
            return true;
        }
    }
    return false;
}

void CollectArrayPaths(IShellItemArray* items, std::vector<std::wstring>& outPaths, bool stopAtFirst) {
    if (items == nullptr) {
        return;
    }
    DWORD count = 0;
    if (FAILED(items->GetCount(&count))) {
        return;
    }
    for (DWORD i = 0; i < count; ++i) {
        ComPtr<IShellItem> item;
        if (SUCCEEDED(items->GetItemAt(i, item.Put()))) {
            std::wstring path;
            if (TryGetFileSystemPath(item.Get(), path) && !ContainsPath(outPaths, path)) {
                outPaths.push_back(std::move(path));
                if (stopAtFirst) {
                    return;
                }
            }
        }
    }
}

bool TryGetSiteFolderPath(IUnknown* site, std::wstring& outPath) {
    if (site == nullptr) {
        return false;
    }
    ComPtr<IServiceProvider> serviceProvider;
    if (FAILED(site->QueryInterface(IID_IServiceProvider, reinterpret_cast<void**>(serviceProvider.Put())))) {
        return false;
    }
    ComPtr<IShellBrowser> browser;
    if (FAILED(serviceProvider->QueryService(
            SID_STopLevelBrowser,
            IID_IShellBrowser,
            reinterpret_cast<void**>(browser.Put())))) {
        return false;
    }
    ComPtr<IShellView> shellView;
    if (FAILED(browser->QueryActiveShellView(shellView.Put()))) {
        return false;
    }
    ComPtr<IFolderView> folderView;
    if (FAILED(shellView->QueryInterface(IID_IFolderView, reinterpret_cast<void**>(folderView.Put())))) {
        return false;
    }
    ComPtr<IUnknown> folder;
    if (FAILED(folderView->GetFolder(IID_IUnknown, reinterpret_cast<void**>(folder.Put())))) {
        return false;
    }
    ComPtr<IShellItem> item;
    if (FAILED(SHGetItemFromObject(folder.Get(), IID_IShellItem, reinterpret_cast<void**>(item.Put())))) {
        return false;
    }
    return TryGetFileSystemPath(item.Get(), outPath);
}

class AortaExplorerCommand final : public IExplorerCommand, public IObjectWithSite {
public:
    AortaExplorerCommand() noexcept {
        g_objectCount.fetch_add(1, std::memory_order_relaxed);
    }

    ~AortaExplorerCommand() {
        {
            SrwLockGuard guard(m_siteLock);
            if (m_site != nullptr) {
                m_site->Release();
                m_site = nullptr;
            }
        }
        g_objectCount.fetch_sub(1, std::memory_order_release);
    }

    AortaExplorerCommand(const AortaExplorerCommand&) = delete;
    AortaExplorerCommand& operator=(const AortaExplorerCommand&) = delete;

    // IUnknown
    STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
        if (ppv == nullptr) {
            return E_POINTER;
        }
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IExplorerCommand)) {
            *ppv = static_cast<IExplorerCommand*>(this);
        } else if (IsEqualIID(riid, IID_IObjectWithSite)) {
            *ppv = static_cast<IObjectWithSite*>(this);
        } else {
            *ppv = nullptr;
            return E_NOINTERFACE;
        }
        AddRef();
        return S_OK;
    }

    STDMETHODIMP_(ULONG) AddRef() override {
        return m_refCount.fetch_add(1, std::memory_order_relaxed) + 1;
    }

    STDMETHODIMP_(ULONG) Release() override {
        const ULONG remaining = m_refCount.fetch_sub(1, std::memory_order_acq_rel) - 1;
        if (remaining == 0) {
            delete this;
        }
        return remaining;
    }

    // IExplorerCommand
    STDMETHODIMP GetTitle(IShellItemArray*, LPWSTR* ppszName) override {
        if (ppszName == nullptr) {
            return E_POINTER;
        }
        return SHStrDupW(kMenuTitle, ppszName);
    }

    STDMETHODIMP GetIcon(IShellItemArray*, LPWSTR* ppszIcon) override {
        if (ppszIcon == nullptr) {
            return E_POINTER;
        }
        *ppszIcon = nullptr;
        try {
            std::wstring dir;
            if (!GetModuleDirectory(dir)) {
                return E_NOTIMPL;
            }
            const std::wstring icoPath = JoinPath(dir, L"Aorta.ico");
            if (FileExists(icoPath)) {
                const std::wstring iconSpec = icoPath + L",0";
                return SHStrDupW(iconSpec.c_str(), ppszIcon);
            }
            const std::wstring exePath = JoinPath(dir, L"Aorta.exe");
            if (FileExists(exePath)) {
                const std::wstring iconSpec = exePath + L",0";
                return SHStrDupW(iconSpec.c_str(), ppszIcon);
            }
            return E_NOTIMPL;
        } catch (const std::bad_alloc&) {
            return E_OUTOFMEMORY;
        } catch (...) {
            return E_FAIL;
        }
    }

    STDMETHODIMP GetToolTip(IShellItemArray*, LPWSTR* ppszInfotip) override {
        if (ppszInfotip == nullptr) {
            return E_POINTER;
        }
        return SHStrDupW(kMenuToolTip, ppszInfotip);
    }

    STDMETHODIMP GetCanonicalName(GUID* pguidCommandName) override {
        if (pguidCommandName == nullptr) {
            return E_POINTER;
        }
        *pguidCommandName = CLSID_AortaExplorerCommand;
        return S_OK;
    }

    STDMETHODIMP GetState(IShellItemArray* psiItemArray, BOOL, EXPCMDSTATE* pCmdState) override {
        if (pCmdState == nullptr) {
            return E_POINTER;
        }
        *pCmdState = ECS_HIDDEN;
        try {
            std::vector<std::wstring> targets;
            CollectArrayPaths(psiItemArray, targets, true);
            if (targets.empty()) {
                ComPtr<IUnknown> site;
                CopySite(site);
                std::wstring folderPath;
                if (TryGetSiteFolderPath(site.Get(), folderPath)) {
                    targets.push_back(std::move(folderPath));
                }
            }
            if (!targets.empty()) {
                *pCmdState = ECS_ENABLED;
            }
            return S_OK;
        } catch (const std::bad_alloc&) {
            return E_OUTOFMEMORY;
        } catch (...) {
            return E_FAIL;
        }
    }

    STDMETHODIMP Invoke(IShellItemArray* psiItemArray, IBindCtx*) override {
        try {
            std::vector<std::wstring> targets;
            CollectArrayPaths(psiItemArray, targets, false);
            if (targets.empty()) {
                ComPtr<IUnknown> site;
                CopySite(site);
                std::wstring folderPath;
                if (TryGetSiteFolderPath(site.Get(), folderPath)) {
                    targets.push_back(std::move(folderPath));
                }
            }
            if (targets.empty()) {
                return S_OK;
            }

            std::wstring exeDir;
            if (!GetModuleDirectory(exeDir)) {
                return HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
            }
            const std::wstring exePath = JoinPath(exeDir, L"Aorta.exe");
            if (!FileExists(exePath)) {
                return HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
            }

            std::wstring cmdLine;
            const HRESULT hr = BuildCommandLine(exePath, targets, cmdLine);
            if (FAILED(hr)) {
                return hr;
            }

            STARTUPINFOW startupInfo{};
            startupInfo.cb = sizeof(startupInfo);
            PROCESS_INFORMATION processInfo{};
            const BOOL started = CreateProcessW(
                exePath.c_str(),
                cmdLine.data(),
                nullptr,
                nullptr,
                FALSE,
                CREATE_DEFAULT_ERROR_MODE | CREATE_UNICODE_ENVIRONMENT,
                nullptr,
                exeDir.c_str(),
                &startupInfo,
                &processInfo);
            if (!started) {
                const DWORD err = GetLastError();
                return err != ERROR_SUCCESS ? HRESULT_FROM_WIN32(err) : E_FAIL;
            }
            CloseHandle(processInfo.hThread);
            CloseHandle(processInfo.hProcess);
            return S_OK;
        } catch (const std::bad_alloc&) {
            return E_OUTOFMEMORY;
        } catch (...) {
            return E_FAIL;
        }
    }

    STDMETHODIMP GetFlags(EXPCMDFLAGS* pFlags) override {
        if (pFlags == nullptr) {
            return E_POINTER;
        }
        *pFlags = ECF_DEFAULT;
        return S_OK;
    }

    STDMETHODIMP EnumSubCommands(IEnumExplorerCommand** ppEnum) override {
        if (ppEnum == nullptr) {
            return E_POINTER;
        }
        *ppEnum = nullptr;
        return E_NOTIMPL;
    }

    // IObjectWithSite
    STDMETHODIMP SetSite(IUnknown* pUnkSite) override {
        SrwLockGuard guard(m_siteLock);
        if (m_site != pUnkSite) {
            if (pUnkSite != nullptr) {
                pUnkSite->AddRef();
            }
            if (m_site != nullptr) {
                m_site->Release();
            }
            m_site = pUnkSite;
        }
        return S_OK;
    }

    STDMETHODIMP GetSite(REFIID riid, void** ppvSite) override {
        if (ppvSite == nullptr) {
            return E_POINTER;
        }
        *ppvSite = nullptr;
        ComPtr<IUnknown> site;
        CopySite(site);
        if (!site) {
            return E_FAIL;
        }
        return site->QueryInterface(riid, ppvSite);
    }

private:
    void CopySite(ComPtr<IUnknown>& outSite) noexcept {
        SrwLockGuard guard(m_siteLock);
        if (m_site != nullptr) {
            m_site->AddRef();
            outSite.Attach(m_site);
        } else {
            outSite.Reset();
        }
    }

    std::atomic<ULONG> m_refCount{ 1 };
    SRWLOCK m_siteLock = SRWLOCK_INIT;
    IUnknown* m_site = nullptr;
};

class AortaCommandFactory final : public IClassFactory {
public:
    AortaCommandFactory() noexcept {
        g_objectCount.fetch_add(1, std::memory_order_relaxed);
    }

    ~AortaCommandFactory() {
        g_objectCount.fetch_sub(1, std::memory_order_release);
    }

    AortaCommandFactory(const AortaCommandFactory&) = delete;
    AortaCommandFactory& operator=(const AortaCommandFactory&) = delete;

    // IUnknown
    STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
        if (ppv == nullptr) {
            return E_POINTER;
        }
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IClassFactory)) {
            *ppv = static_cast<IClassFactory*>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }

    STDMETHODIMP_(ULONG) AddRef() override {
        return m_refCount.fetch_add(1, std::memory_order_relaxed) + 1;
    }

    STDMETHODIMP_(ULONG) Release() override {
        const ULONG remaining = m_refCount.fetch_sub(1, std::memory_order_acq_rel) - 1;
        if (remaining == 0) {
            delete this;
        }
        return remaining;
    }

    // IClassFactory
    STDMETHODIMP CreateInstance(IUnknown* pUnkOuter, REFIID riid, void** ppvObject) override {
        if (ppvObject == nullptr) {
            return E_POINTER;
        }
        *ppvObject = nullptr;
        if (pUnkOuter != nullptr) {
            return CLASS_E_NOAGGREGATION;
        }
        auto* command = new (std::nothrow) AortaExplorerCommand();
        if (command == nullptr) {
            return E_OUTOFMEMORY;
        }
        const HRESULT hr = command->QueryInterface(riid, ppvObject);
        command->Release();
        return hr;
    }

    STDMETHODIMP LockServer(BOOL fLock) override {
        if (fLock) {
            g_objectCount.fetch_add(1, std::memory_order_relaxed);
        } else {
            g_objectCount.fetch_sub(1, std::memory_order_release);
        }
        return S_OK;
    }

private:
    std::atomic<ULONG> m_refCount{ 1 };
};

} // namespace

BOOL APIENTRY DllMain(HINSTANCE hInstance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_module = hInstance;
        DisableThreadLibraryCalls(hInstance);
    }
    return TRUE;
}

STDAPI DllGetClassObject(_In_ REFCLSID rclsid, _In_ REFIID riid, _Outptr_ void** ppv) {
    if (ppv == nullptr) {
        return E_POINTER;
    }
    *ppv = nullptr;
    if (!IsEqualCLSID(rclsid, CLSID_AortaExplorerCommand)) {
        return CLASS_E_CLASSNOTAVAILABLE;
    }
    auto* factory = new (std::nothrow) AortaCommandFactory();
    if (factory == nullptr) {
        return E_OUTOFMEMORY;
    }
    const HRESULT hr = factory->QueryInterface(riid, ppv);
    factory->Release();
    return hr;
}

STDAPI DllCanUnloadNow(void) {
    return g_objectCount.load(std::memory_order_acquire) == 0 ? S_OK : S_FALSE;
}
