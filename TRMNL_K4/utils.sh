# ----------------------------- UTILITY FUNCTIONS -------------------------------- #
get_kindle_battery() {                                                                    
  # Run the command and capture its output                                                
  local percent=$(grep -o "[0-9]*" /sys/devices/system/yoshi_battery/yoshi_battery0/battery_capacity)                                  
                                                                                                                                                                 
  # Return just the number                                                                
  echo "$percent"                                                                   
}                                                                                         


get_kindle_rssi() {                                                                    
  # Run the command and capture its output                                                
  local unsigned_rssi=$(cat /sys/class/net/wlan0/wireless/level)                                  
  local signed_rssi=$((unsigned_rssi - 256))                                                                                                                                    
  # Return just the number                                                                
  echo "$signed_rssi"                                                                   
}      


get_kindle_width() {                                                                      
  # Run the command and capture its output                                                
  local result=$(eips -i)                                                                                                                                                       
  # Extract xres using grep and awk                                                       
  local xres=$(echo "$result" | grep "xres:" | head -1 | awk '{print $2}')                                                                                                       
  # Return just the width value                                                           
  echo "$xres"                                                                            
}                                                                                         
                                                                                          
get_kindle_height() {                                                                     
  # Run the command and capture its output                                                
  local result=$(eips -i)                                                                                                                                                        
  # Extract yres using grep and awk                                                       
  local yres=$(echo "$result" | grep "yres:" | head -1 | awk '{print $4}')                                                                                                     
  # Return just the height value                                                          
  echo "$yres"                                                                            
}

get_kindle_mac() {
  local mac=$(ip link show wlan0 | grep link/ether | awk '{print $2}')
  echo "$mac"
}


# Helper to track a text-based "cursor" for debug lines
DEBUG_X=0
DEBUG_Y=0

# Prints debug lines in text mode at the next (col=DEBUG_X, row=DEBUG_Y)
# and increments DEBUG_Y for each new line.
eips_debug() {
  if [ "$DEBUG_MODE" = true ]; then
    eips "${DEBUG_X}" "${DEBUG_Y}" "$1"
    echo "$1" #Also echo to terminal
    DEBUG_Y=$((DEBUG_Y+1))
  fi
}

kill_services() {
# disable screensaver
  lipc-set-prop com.lab126.powerd preventScreenSaver 1
# Shutdown as many services as possible
  eips_debug "kill services, 5s"
  /etc/init.d/framework stop
  /etc/init.d/powerd stop
  /etc/init.d/phd stop
  /etc/init.d/volumd stop
  /etc/init.d/lipc-daemon stop
  /etc/init.d/tmd stop
  /etc/init.d/webreaderd stop
  /etc/init.d/browserd stop
  killall lipc-wait-event
  /etc/init.d/pmond stop
  /etc/init.d/cron stop
  sleep 5
}

enable_wifi() {
  eips_debug "enable Wifi, 20s"
  /usr/bin/lipc-set-prop com.lab126.cmd wirelessEnable 1

  while true; do
      # 1. Check for an IP address on the specified interface using awk
      # 'ip addr show $WIFI_INTERFACE' displays interface details
      # 'awk "/inet / {print \$2; exit}"' finds the first line with "inet " and prints the second field (the IP)
      local IP_ADDRESS=$(ip addr show "$WIFI_INTERFACE" | awk "/inet / {print \$2; exit}" | cut -d/ -f1)

      if [ -z "$IP_ADDRESS" ]; then
          eips_debug "$WIFI_INTERFACE no IP address."
      else
          eips_debug "$WIFI_INTERFACE IP: $IP_ADDRESS"
          #sleep to allow Wifi to settle for RSSI
          sleep 3 
          return
      fi
      sleep 1
  done
}

disable_wifi() {
  eips_debug "disable Wifi, 10s"
  /usr/bin/lipc-set-prop com.lab126.cmd wirelessEnable 0
  while true; do
      # 1. Check for an IP address on the specified interface using awk
      # 'ip addr show $WIFI_INTERFACE' displays interface details
      # 'awk "/inet / {print \$2; exit}"' finds the first line with "inet " and prints the second field (the IP)
      local IP_ADDRESS=$(ip addr show "$WIFI_INTERFACE" | awk "/inet / {print \$2; exit}" | cut -d/ -f1)

      if [ -z "$IP_ADDRESS" ]; then
          eips_debug "$WIFI_INTERFACE no IP address."
          sleep 3
          return
      else
          eips_debug "$WIFI_INTERFACE IP: $IP_ADDRESS"
      fi
      sleep 1
  done
}

set_time() {
  eips_debug "Update NTP Time"
  ntpdate -u pool.ntp.org
  hwclock -w
}


go_to_sleep() {
    eips_debug "go to sleep, $REFRESH_RATE"
    echo "" > /sys/class/rtc/rtc1/wakealarm
    # Following line contains sleep time in seconds
    echo "+$REFRESH_RATE" > /sys/class/rtc/rtc1/wakealarm
    # Following line will put device into deep sleep until the alarm above is triggered
    echo mem > /sys/power/state  
}


SERVER_LOGID=0
server_log() {
  local LOGLEVEL="$1"
  local LOGMESSAGE="$2"
  local TS=$(date +%s) # Get current Unix timestamp
  local 

  # Construct the JSON payload using jq
  local PAYLOAD=$(jq -n \
                        --arg ts "$TS" \
                        --arg level "$LOGLEVEL" \
                        --arg msg "$LOGMESSAGE" \
                        --arg id "$SERVER_LOGID" \
                        --arg rssi $(get_kindle_rssi) \
                        --arg refresh_rate "$REFRESH_RATE" \
                        --arg fw_version "$FIRMWARE_VERSION" \
                        --arg memfree "$(grep MemFree /proc/meminfo | awk '{print $2}')" \
                        --arg memtotal "$(grep MemTotal /proc/meminfo | awk '{print $2}')" \
  '{
    "log": {
      "logs_array": [
        {
          "log_message": $msg,
          "level": $level,
          "creation_timestamp": ($ts | tonumber),
          "log_id": $id,
          "device_status_stamp": {
            "wifi_rssi_level": $rssi,
            "wifi_status": "connected",
            "refresh_rate": $refresh_rate,
            "time_since_last_sleep_start": 0,
            "current_fw_version": $fw_version,
            "special_function": "none",
            "battery_voltage": 0,
            "wakeup_reason": "timer",
            "free_heap_size": $memfree,
            "max_alloc_size": $memtotal
          }
        }
      ]
    }
  }') 

  # Execute the xh command and capture its response
  local RESPONSE="$(
    echo "$PAYLOAD" | ./xh --verify "no" post "${BASE_URL}/api/log" \
      "id:$MAC" \
      "access-token:$API_KEY" \
      "battery-percent:$BATTERY_PERCENT" \
      "rssi:$RSSI" \
      "user-agent:$USER_AGENT"
  )"

  # Optional: Print the response for debugging
  #echo "Log server response: $RESPONSE"
  SERVER_LOGID=$((SERVER_LOGID+1))
}
