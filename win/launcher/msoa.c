/* msoa.exe is what winget and a Windows shortcut can launch: a portable package
   names an executable, and msoa.cmd is not one. So this launcher only finds
   msoa.ps1 next to itself, runs it, and returns the code it gets back. */

#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>

#define MSOA_SCRIPT L"msoa.ps1"
#define LAUNCH_FAILED 127
#define SCRIPT_CAPACITY 32768

/* Every argument exactly as typed: the raw command line still carries the
   quoting that argv would have lost (a path with spaces, an empty argument, a
   bare "--"), so the tail is copied over instead of re-quoted. */
static const wchar_t *arguments_as_typed(void)
{
  const wchar_t *p = GetCommandLineW();

  if (p == NULL) return L"";
  if (*p == L'"') {
    p++;
    while (*p != L'\0' && *p != L'"') p++;
    if (*p == L'"') p++;
  } else {
    while (*p != L'\0' && *p != L' ' && *p != L'\t') p++;
  }
  while (*p == L' ' || *p == L'\t') p++;
  return p;
}

/* The script in the directory this exe ran from: msoa.exe is installed into
   win\bin, next to msoa.ps1 and msoa.cmd, so it is found wherever the package
   is unpacked and never through PATH or the current directory. */
static BOOL script_beside_exe(wchar_t *out, size_t capacity)
{
  DWORD length = GetModuleFileNameW(NULL, out, (DWORD)capacity);
  wchar_t *slash;
  wchar_t *forward;
  size_t used;

  if (length == 0 || (size_t)length >= capacity) return FALSE;
  slash = wcsrchr(out, L'\\');
  forward = wcsrchr(out, L'/');
  if (slash == NULL || (forward != NULL && forward > slash)) slash = forward;
  if (slash == NULL) return FALSE;
  slash[1] = L'\0';
  used = wcslen(out);
  if (used + (sizeof MSOA_SCRIPT) / sizeof(wchar_t) > capacity) return FALSE;
  memcpy(out + used, MSOA_SCRIPT, sizeof MSOA_SCRIPT);
  return TRUE;
}

int wmain(int argc, wchar_t **argv)
{
  wchar_t script[SCRIPT_CAPACITY];
  wchar_t *command_line;
  const wchar_t *tail;
  size_t capacity;
  size_t used;
  STARTUPINFOW startup;
  PROCESS_INFORMATION process;
  DWORD status = LAUNCH_FAILED;

  (void)argc;
  (void)argv;

  if (!script_beside_exe(script, SCRIPT_CAPACITY)) {
    fwprintf(stderr, L"msoa: cannot determine where this exe runs from\n");
    return LAUNCH_FAILED;
  }

  tail = arguments_as_typed();
  capacity = wcslen(script) + wcslen(tail) + 128;
  command_line = (wchar_t *)calloc(capacity, sizeof(wchar_t));
  if (command_line == NULL) {
    fwprintf(stderr, L"msoa: out of memory while building the command line\n");
    return LAUNCH_FAILED;
  }

  /* The Windows PowerShell every supported Windows has; -NoProfile and
     -ExecutionPolicy Bypass are per process, so a machine whose policy forbids
     scripts still runs msoa and the policy itself is left alone. */
  if (swprintf(command_line, capacity,
               L"powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"%ls\"",
               script) < 0) {
    fwprintf(stderr, L"msoa: the path to msoa.ps1 is too long\n");
    free(command_line);
    return LAUNCH_FAILED;
  }

  if (*tail != L'\0') {
    used = wcslen(command_line);
    memcpy(command_line + used, L" ", sizeof(wchar_t));
    memcpy(command_line + used + 1, tail, (wcslen(tail) + 1) * sizeof(wchar_t));
  }

  ZeroMemory(&startup, sizeof startup);
  startup.cb = sizeof startup;
  ZeroMemory(&process, sizeof process);

  if (!CreateProcessW(NULL, command_line, NULL, NULL, TRUE, 0, NULL, NULL,
                      &startup, &process)) {
    DWORD error = GetLastError();
    fwprintf(stderr, L"msoa: cannot start powershell (error %lu)\n",
             (unsigned long)error);
    free(command_line);
    return LAUNCH_FAILED;
  }

  WaitForSingleObject(process.hProcess, INFINITE);
  if (!GetExitCodeProcess(process.hProcess, &status)) status = LAUNCH_FAILED;
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  free(command_line);

  /* msoa's own exit code, unchanged: a command line port is only usable from a
     script if what it returns is what the command returned. */
  return (int)status;
}
