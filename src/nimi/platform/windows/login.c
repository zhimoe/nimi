#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdlib.h>
#include <wchar.h>
#include "login.h"

static const wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
static const wchar_t kApprovedKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run";

static int delete_reg_value(const wchar_t *subkey, const wchar_t *name) {
    HKEY key = NULL;
    LONG status = RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0, KEY_SET_VALUE, &key);
    if (status == ERROR_FILE_NOT_FOUND) return 1;
    if (status != ERROR_SUCCESS) return 0;
    status = RegDeleteValueW(key, name);
    RegCloseKey(key);
    return (status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND) ? 1 : 0;
}

int nimi_win_login_set(const wchar_t *value_name, const wchar_t *command, int enabled) {
    if (!value_name || !*value_name) return 0;
    if (!enabled) {
        int ok = delete_reg_value(kRunKey, value_name);
        delete_reg_value(kApprovedKey, value_name);
        return ok;
    }
    if (!command || !*command) return 0;
    HKEY key = NULL;
    LONG status = RegCreateKeyExW(HKEY_CURRENT_USER, kRunKey, 0, NULL, 0,
                                  KEY_SET_VALUE, NULL, &key, NULL);
    if (status != ERROR_SUCCESS) return 0;
    DWORD bytes = (DWORD)((wcslen(command) + 1) * sizeof(wchar_t));
    status = RegSetValueExW(key, value_name, 0, REG_SZ,
                            (const BYTE *)command, bytes);
    RegCloseKey(key);
    if (status != ERROR_SUCCESS) return 0;
    /* Clear any prior Task Manager Startup disabled flag so re-enabling takes effect. */
    delete_reg_value(kApprovedKey, value_name);
    return 1;
}

int nimi_win_login_get(const wchar_t *value_name, const wchar_t *expected_command) {
    if (!value_name || !*value_name || !expected_command) return 0;
    HKEY key = NULL;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kRunKey, 0, KEY_QUERY_VALUE, &key) !=
        ERROR_SUCCESS) {
        return 0;
    }
    DWORD kind = 0, size = 0;
    LONG status = RegQueryValueExW(key, value_name, NULL, &kind, NULL, &size);
    if (status != ERROR_SUCCESS || (kind != REG_SZ && kind != REG_EXPAND_SZ) ||
        size < sizeof(wchar_t)) {
        RegCloseKey(key);
        return 0;
    }
    wchar_t *buf = (wchar_t *)calloc((size / sizeof(wchar_t)) + 2, sizeof(wchar_t));
    if (!buf) {
        RegCloseKey(key);
        return 0;
    }
    status = RegQueryValueExW(key, value_name, NULL, &kind, (LPBYTE)buf, &size);
    RegCloseKey(key);
    if (status != ERROR_SUCCESS) {
        free(buf);
        return 0;
    }
    int matches = (_wcsicmp(buf, expected_command) == 0);
    free(buf);
    if (!matches) return 0;

    /* Check if Task Manager's Startup page disabled the entry (odd first byte). */
    HKEY appKey = NULL;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kApprovedKey, 0, KEY_QUERY_VALUE,
                      &appKey) == ERROR_SUCCESS) {
        BYTE state[32];
        DWORD stateSize = sizeof(state);
        DWORD stateKind = 0;
        if (RegQueryValueExW(appKey, value_name, NULL, &stateKind,
                             state, &stateSize) == ERROR_SUCCESS &&
            stateSize > 0 && (state[0] & 1) != 0) {
            RegCloseKey(appKey);
            return 0;
        }
        RegCloseKey(appKey);
    }
    return 1;
}
