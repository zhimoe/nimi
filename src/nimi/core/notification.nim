## Local notifications and activation while the app is running.

import ../platform/contract

type NotificationOptions* = PlatformNotification

proc notify*(opts: NotificationOptions) =
  if currentBackend != nil and currentBackend.notify != nil:
    currentBackend.notify(opts)

proc notify*(title, body: string) =
  notify(NotificationOptions(title: title, body: body))
