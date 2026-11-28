#!/bin/bash

usage() {
  echo "Usage: $0 [-l normal|verbose|distance] <ratgdo_hostname_or_ip> [log_file]"
  echo ""
  echo "Options:"
  echo "  -l, --log-level <level>  ESPHome firmware log level during capture (default: verbose)"
  echo "                             normal   - standard firmware logs"
  echo "                             verbose  - include protocol and command debug logs"
  echo "                             distance - verbose logs plus rapid Disco distance sensor readings"
  echo "  -h, --help               Show this help message"
  echo ""
  echo "Alternatively set HOST, LOG_FILE, and LOG_LEVEL environment variables."
}

LOG_LEVEL_ARG="${LOG_LEVEL:-verbose}"
POSITIONAL=()

while [ $# -gt 0 ]; do
  case "$1" in
    -l|--log-level)
      if [ $# -lt 2 ]; then
        echo "❌ Missing value for $1"
        usage
        exit 1
      fi
      LOG_LEVEL_ARG="$2"
      shift 2
      ;;
    --log-level=*)
      LOG_LEVEL_ARG="${1#*=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "❌ Unknown option: $1"
      usage
      exit 1
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

# HOST from positional argument 1 with environment var fallback
# LOG_FILE from optional positional argument 2 with environment var fallback
HOST="${POSITIONAL[0]:-${HOST:-}}"
LOG_FILE="${POSITIONAL[1]:-${LOG_FILE:-/dev/null}}"

if [ -z "$HOST" ]; then
  usage
  exit 1
fi

LOG_LEVEL_LOWER=$(printf "%s" "$LOG_LEVEL_ARG" | tr '[:upper:]' '[:lower:]')
INCLUDE_DISTANCE=0
case "$LOG_LEVEL_LOWER" in
  normal)
    TARGET_OPTION="Normal"
    ENCODED_OPTION="Normal"
    ;;
  verbose)
    TARGET_OPTION="Verbose"
    ENCODED_OPTION="Verbose"
    ;;
  distance|"verbose with distance"|verbose_distance)
    TARGET_OPTION="Verbose with distance"
    ENCODED_OPTION="Verbose%20with%20distance"
    INCLUDE_DISTANCE=1
    ;;
  *)
    echo "❌ Invalid log level '$LOG_LEVEL_ARG'. Expected: normal, verbose, or distance."
    exit 1
    ;;
esac

# Check if the host is reachable
echo "Pinging $HOST..."
ping -c 1 -W 2 "$HOST" > /dev/null 2>&1

if [ $? -ne 0 ]; then
  echo "❌ Host $HOST is unreachable."
  exit 1
else
  echo "✅ Host $HOST is reachable."
fi

# Check if http://HOST/events returns HTTP 200 (ESPHome detected)
URL="http://$HOST/events"
IS_ESPHOME=0
RESTORE_LOG_LEVEL=0
echo "Checking firmware type..."

# Test if the /events endpoint exists using GET with a time limit of 5 seconds,
# since HEAD is not implemented. We use 5 seconds because mDNS resolution can sometimes be slow.
STATUS_CODE=$(curl -4 -m 5 -s -o /dev/null -w "%{http_code}" "$URL")

if [ "$STATUS_CODE" -eq 200 ]; then
  IS_ESPHOME=1
  echo "✅ ratgdo-esphome detected"
else
  # Test if the homekit firmware subscribe endpoint exists
  HOMEKIT_SUB_URL="http://$HOST/rest/events/subscribe?id=ratgdo-logger&log=1"
  STATUS_CODE_HOMEKIT=$(curl -4 -m 5 -s -o /dev/null -w "%{http_code}" "$HOMEKIT_SUB_URL")
  if [ "$STATUS_CODE_HOMEKIT" -eq 200 ]; then
    echo "✅ ratgdo-homekit detected"
    EVENT_CHANNEL=$(curl -4 -m 5 -s "$HOMEKIT_SUB_URL")
    URL="http://$HOST$EVENT_CHANNEL?id=ratgdo-logger"
  else
    echo "❌ unknown firmware type"
    exit 1
  fi
fi

CLEANED_UP=0
CURL_PID=""
cleanup() {
  if [ "$CLEANED_UP" -eq 1 ]; then
    return
  fi
  CLEANED_UP=1
  if [ -n "$CURL_PID" ] && kill -0 "$CURL_PID" 2>/dev/null; then
    kill "$CURL_PID" 2>/dev/null || true
  fi
  if [ "$RESTORE_LOG_LEVEL" -eq 1 ]; then
    echo ""
    echo "Restoring firmware log level to 'Normal'..."
    curl -4 -m 5 -s -o /dev/null -d "" "http://$HOST/select/Log%20level/set?option=Normal" || true
  fi
}

trap 'cleanup; exit 0' INT TERM
trap 'cleanup' EXIT

if [ "$IS_ESPHOME" -eq 1 ]; then
  SELECT_RESPONSE=$(curl -4 -m 5 -s -w "\n%{http_code}" "http://$HOST/select/Log%20level?detail=all")
  SELECT_STATUS=$(printf "%s\n" "$SELECT_RESPONSE" | tail -n 1)
  if [ "$SELECT_STATUS" = "200" ]; then
    if [ "$TARGET_OPTION" = "Verbose with distance" ] && [[ "$SELECT_RESPONSE" != *"Verbose with distance"* ]]; then
      echo "ℹ️  Device does not have a distance sensor; using 'Verbose' log level."
      TARGET_OPTION="Verbose"
      ENCODED_OPTION="Verbose"
    fi
    SET_STATUS=$(curl -4 -m 5 -s -o /dev/null -w "%{http_code}" -d "" "http://$HOST/select/Log%20level/set?option=$ENCODED_OPTION")
    if [ "$SET_STATUS" = "200" ]; then
      echo "✅ Firmware log level set to '$TARGET_OPTION'"
      if [ "$TARGET_OPTION" != "Normal" ]; then
        RESTORE_LOG_LEVEL=1
      fi
    else
      echo "⚠️  Failed to set firmware log level (HTTP $SET_STATUS)"
    fi
  else
    echo "ℹ️  Firmware does not support runtime log level switching; capturing at current device level."
  fi
fi

# Begin log capture
echo "$(date -u +"%Y-%m-%dT%H:%M:%SZ") Logging started" >>"$LOG_FILE"
exec 3< <(curl -4 -s --no-buffer "$URL")
CURL_PID=$!

while IFS= read -r line <&3; do
  clean_line=$(printf "%s" "$line" | tr -d '\r')
  if [[ "$clean_line" == "event: log" ]] || [[ "$clean_line" == "event: logger" ]]; then
    IFS= read -r next_line <&3 || break
    next_line_clean=$(printf "%s" "$next_line" | tr -d '\r')
    if [ "$IS_ESPHOME" -eq 1 ] && [ "$INCLUDE_DISTANCE" -eq 0 ]; then
      if [[ "$next_line_clean" =~ \[ratgdo:[0-9]+\]:\ (pct_in_range|Off\ counter): ]]; then
        continue
      fi
    fi
    timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    output_line="$timestamp $next_line_clean"
    echo "$output_line"
    if [ "$LOG_FILE" != "/dev/null" ]; then
      echo "$output_line" >>"$LOG_FILE"
    fi
  fi
done

exec 3<&-
