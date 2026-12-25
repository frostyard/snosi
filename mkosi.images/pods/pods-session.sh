#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Pods can serve status and watch for hotplug even without BlueZ. Drop only
# the expected missing-bus-name diagnostic; keep other errors and let
# systemd supervise Pods directly. LogFilterPatterns= is system-unit-only.
exec /usr/bin/pods daemon 2> >(/usr/bin/sed -uE "/^bluez: cannot read BlueZ's devices: org[.]freedesktop[.]DBus[.]Error[.](ServiceUnknown|NameHasNoOwner)$/d" >&2)
