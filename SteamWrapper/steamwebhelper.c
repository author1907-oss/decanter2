/* Stands in for Steam's steamwebhelper.exe, which draws a black window on Wine for Mac.
 * Starts the renamed original (steamwebhelper_real.exe, same folder) with the same arguments
 * plus switches that turn off the separate GPU process, then waits and passes on its exit code. */
#include <windows.h>
#include <stdlib.h>
#include <wchar.h>

/* Decanter looks for this text to tell its wrapper apart from Valve's file. */
__attribute__((used)) static const char marker[] = "DECANTER-STEAM-WRAPPER";

static const wchar_t *after_program_name(const wchar_t *p) {
    if (*p == L'"') {
        for (p++; *p && *p != L'"'; p++) {}
        if (*p) p++;
    } else {
        while (*p && *p != L' ' && *p != L'\t') p++;
    }
    return p;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR unused, int show) {
    static wchar_t real[32768];
    DWORD length = GetModuleFileNameW(NULL, real, 32000);
    if (length == 0 || length >= 32000) return 1;
    wchar_t *slash = wcsrchr(real, L'\\');
    if (!slash) return 1;
    wcscpy(slash + 1, L"steamwebhelper_real.exe");

    const wchar_t *rest = after_program_name(GetCommandLineW());
    /* Child processes carry --type=; only the top one needs the switches. */
    const wchar_t *extra = wcsstr(rest, L"--type=") ? L"" : L" --disable-gpu --single-process";
    size_t size = wcslen(real) + wcslen(rest) + wcslen(extra) + 8;
    wchar_t *command = malloc(size * sizeof(wchar_t));
    if (!command) return 1;
    _snwprintf(command, size, L"\"%ls\"%ls%ls", real, rest, extra);

    STARTUPINFOW startup;
    GetStartupInfoW(&startup);
    PROCESS_INFORMATION child;

    /* If Steam ends this process, the real helper has to end with it. */
    HANDLE job = CreateJobObjectW(NULL, NULL);
    if (job) {
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
        limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof limits);
    }
    if (!CreateProcessW(real, command, NULL, NULL, TRUE, CREATE_SUSPENDED, NULL, NULL, &startup, &child)) return 1;
    if (job) AssignProcessToJobObject(job, child.hProcess);
    ResumeThread(child.hThread);

    WaitForSingleObject(child.hProcess, INFINITE);
    DWORD code = 1;
    GetExitCodeProcess(child.hProcess, &code);
    return (int)code;
}
