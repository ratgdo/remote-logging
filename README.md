Scripts for remote logging data from ratgdo

## ESPHome Log Levels

When connected to a `ratgdo-esphome` device that supports runtime log levels, the logger automatically switches the firmware to `Verbose` when capture starts and restores it to `Normal` on exit (`Ctrl+C` or `docker stop`). The firmware setting is runtime-only and also resets to `Normal` if the device reboots. Log level switching only applies to `ratgdo-esphome` devices; `ratgdo-homekit` devices are unaffected.

Available log levels:
* `verbose` *(default)*: Captures full protocol, command, door state, and encoder debug logs while excluding rapid Disco distance sensor readings (`pct_in_range`, `Off counter`, and VL53L4CX range measurements).
* `normal`: Captures standard firmware logs without verbose protocol traces.
* `distance`: Selects the `Verbose with distance` firmware tier on the ratgdo32 disco, capturing `verbose` logs plus rapid vehicle presence (`pct_in_range`, `Off counter`) and VL53L4CX distance sensor readings.

## macOS & Linux
* Usage: `./ratgdo-logger.sh [-l normal|verbose|distance] <RATGDO HOSTNAME OR IP> [OPTIONAL OUTPUT LOG FILE]`
* To capture to a file append the optional `[OPTIONAL OUTPUT LOG FILE]`.
* Optionally, you can specify the ratgdo hostname/ip, output log file, and log level by setting the environment variables `HOST`, `LOG_FILE`, and `LOG_LEVEL`, respectively.

**Examples:**
```bash
$ ./ratgdo-logger.sh 10.0.1.191
Pinging 10.0.1.191...
✅ Host 10.0.1.191 is reachable.
Checking firmware type...
✅ ratgdo-esphome detected
✅ Firmware log level set to 'Verbose'
2025-08-01T12:20:03Z data: [D][ratgdo_secplus2:322]: Received packet: [55:01:00:94:3F:38:DA:FC:72:BE:FF:91:12:E9:D0:02:A9:74:9C]
2025-08-01T12:20:03Z data: [D][ratgdo_secplus2:383]: [12045] received rolling=0004e42 fixed=009a56f0fa data=02600281
2025-08-01T12:20:03Z data: [D][ratgdo_secplus2:391]: cmd=081 (STATUS) byte2=02 byte1=60 nibble=2
2025-08-01T12:20:03Z data: [D][ratgdo:275]: Door state=CLOSED

# Include rapid vehicle distance sensor logs on ratgdo32 disco:
$ ./ratgdo-logger.sh -l distance 10.0.1.191 disco.log
```

## Windows PowerShell
* Usage: `.\ratgdo-logger.ps1 -HostName <RATGDO HOSTNAME OR IP> [-LogLevel Normal|Verbose|Distance]`
* To capture to a file append the command with: ` > my.log`

## Docker

**Launch background log collector:**

```bash
docker run -d -e HOST="<RATGDO HOSTNAME OR IP>" \
    -e LOG_LEVEL="verbose" \
    -v ratgdo-log:/log \
    --name ratgdo-logger \
    --restart unless-stopped \
    ghcr.io/ratgdo/remote-logging:latest
```

**Show logs:**

```bash
# add -f for live logs
docker logs ratgdo-logger
# or
docker run --rm -v ratgdo-log:/l busybox cat /l/ratgdo.log
```

**Stop collection:**

```bash
docker stop ratgdo-logger
```

<details>
<summary><b>Compose/stack example</b></summary>

```yaml
version: "3.8"
services:
  ratgdo-logger:
    image: ghcr.io/ratgdo/remote-logging:latest
    environment:
      HOST: "<RATGDO HOSTNAME OR IP>"
      LOG_LEVEL: "verbose"
    volumes:
      - ratgdo-log:/log
    restart: unless-stopped
volumes:
  ratgdo-log:
```
</details>
