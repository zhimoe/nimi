## Local notifications and activation while the app is running.

import ../platform/contract

type
  NotificationOptions* = object
    title*: string
    subtitle*: string
    body*: string
    onClick*: proc() {.closure.}

proc notify*(opts: NotificationOptions) =
  if currentBackend != nil and currentBackend.notify != nil:
    currentBackend.notify(PlatformNotification(
      title: opts.title,
      subtitle: opts.subtitle,
      body: opts.body,
      onClick: opts.onClick))

proc notify*(title, body: string) =
  notify(NotificationOptions(title: title, body: body))
