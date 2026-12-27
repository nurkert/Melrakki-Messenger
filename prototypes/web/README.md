# Prototype 17: a service's page inside the app

Shows an invented service in the web engine of each system and tries to lead it out of its domain. Results: `docs/prototypes/17-web-sign-in.md`.

```sh
python3 service.py FOLDER                 # the service, its certificate and `seen`, all requests
swiftc -swift-version 5 -o web darwin/main.swift && ./web PORT FOLDER/service.pem script frame   # PORT is 40065
docker run --rm --init -v "$PWD:/web:ro" IMAGE sh /web/linux/run.sh   # WebKitGTK, Xvfb, strace, dbus
sh android/build.sh FOLDER                # FOLDER/run is the one of service.py; needs JAVA_HOME
adb shell settings put global http_proxy 10.0.2.2:40065
adb shell am start -n test.invented.web/.Main -e paths "'/ok /login /look /try/frame'"
```
