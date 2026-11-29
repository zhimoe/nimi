#ifndef NIMI_WINDOWS_LOGIN_H
#define NIMI_WINDOWS_LOGIN_H
#include <wchar.h>

int nimi_win_login_set(const wchar_t *value_name, const wchar_t *command, int enabled);
int nimi_win_login_get(const wchar_t *value_name, const wchar_t *expected_command);

#endif
