# ----------------------------- UTILITY FUNCTIONS -------------------------------- #

# Device info functions
get_kindle_battery() {
  cat /sys/devices/system/yoshi_battery/yoshi_battery0/battery_capacity | tr -cd '0-9'
}

get_kindle_voltage() {
  awk '{printf "%.2f", $1 / 1000}' \
    /sys/devices/system/yoshi_battery/yoshi_battery0/battery_voltage
}

get_kindle_rssi() {
  awk '{print $1 - 256}' /sys/class/net/wlan0/wireless/level
}      

get_kindle_mac() {
  cat /sys/class/net/wlan0/address
}

# Check if WiFi is connected with IP
is_wifi_connected() {
  [ -f /sys/class/net/wlan0/operstate ] && \
  [ "$(cat /sys/class/net/wlan0/operstate)" = "up" ] && \
  ip addr show wlan0 | grep -q "inet "
}


# Debug output with cursor tracking
DEBUG_X=0
DEBUG_Y=0

eips_debug() {
  if [ "$DEBUG_MODE" = true ]; then
    eips "${DEBUG_X}" "${DEBUG_Y}" "$1"
    echo "$1"
    DEBUG_Y=$((DEBUG_Y + 1))
  fi
}

# Service management
kill_services() {
  # Prevent sleep while setting up
  lipc-set-prop com.lab126.powerd preventScreenSaver 1 || true
  
  eips_debug "Stopping services..."

  for service in framework powerd phd volumd lipc-daemon tmd webreaderd browserd pmond cron; do
    # 1. Check if the init script exists before calling it
    # 2. Add "|| true" to ensure the exit code is always 0
    if [ -f "/etc/init.d/$service" ]; then
       /etc/init.d/"$service" stop >/dev/null 2>&1 || true
    fi
  done
  
  wait
  killall lipc-wait-event >/dev/null 2>&1 || true
  eips_debug "Services stopped."
}

restore_services() {
  reboot
}

# WiFi management
enable_wifi() {
  eips_debug "Enabling WiFi..."
  /usr/bin/lipc-set-prop com.lab126.cmd wirelessEnable 1
  
  local count=0 timeout=30
  while [ "$count" -lt "$timeout" ]; do
    is_wifi_connected && {
      local ip=$(ip addr show wlan0 | awk '/inet / {print $2; exit}')
      eips_debug "Connected IP: $ip"
      sleep 2
      return 0
    }
    
    eips_debug "Waiting for link... ($count)"
    sleep 1
    count=$((count + 1))
  done
  
  eips_debug "WiFi Timeout"
  return 1
}

disable_wifi() {
  eips_debug "Disabling WiFi, waiting 10s..."
  /usr/bin/lipc-set-prop com.lab126.cmd wirelessEnable 0
  
  local count=0 timeout=10
  while [ "$count" -lt "$timeout" ]; do
    local ip=$(ip addr show wlan0 | awk '/inet / {print $2; exit}')
    [ -z "$ip" ] && {
      eips_debug "WiFi disabled."
      return 0
    }
    
    eips_debug "Waiting for WiFi down... ($count)"
    sleep 1
    count=$((count + 1))
  done
}

# Time sync
set_time() {
  eips_debug "Updating NTP time..."
  ntpdate -u pool.ntp.org && hwclock -w
}

# Sleep with alarm
go_to_sleep() {
  eips_debug "Going to sleep for ${REFRESH_RATE}s"
  echo "" > /sys/class/rtc/rtc1/wakealarm
  echo "+${REFRESH_RATE}" > /sys/class/rtc/rtc1/wakealarm
  echo mem > /sys/power/state
}


# Server logging
SERVER_LOGID=0

server_log() {
  local level="$1" message="$2"
  local ts=$(date +%s)
  local rssi=$(get_kindle_rssi)
  local mem_free=$(awk '/MemFree/ {print $2}' /proc/meminfo)
  local mem_total=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
  
  cat <<EOF | ./xh --verify "no" post "${BASE_URL}/api/log" \
      "id:${DEVICE_MAC}" \
      "access-token:${API_KEY}" \
      "battery-percent:${BATTERY_PERCENT}" \
      "rssi:${rssi}" \
      "user-agent:${USER_AGENT}"
{
  "log": {
    "logs_array": [{
      "log_message": "$message",
      "level": "$level",
      "creation_timestamp": $ts,
      "log_id": "$SERVER_LOGID",
      "device_status_stamp": {
        "wifi_rssi_level": "$rssi",
        "wifi_status": "connected",
        "refresh_rate": "$REFRESH_RATE",
        "current_fw_version": "$FIRMWARE_VERSION",
        "free_heap_size": "$mem_free",
        "max_alloc_size": "$mem_total"
      }
    }]
  }
}
EOF
  
  SERVER_LOGID=$((SERVER_LOGID + 1))
}
