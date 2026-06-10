#!/bin/sh
set -e

cleanup() {
  set +e
  if command -v eips_debug >/dev/null 2>&1; then
    eips_debug "Cleanup: putting device to sleep..."
  else
    printf '%s\n' "Cleanup: putting device to sleep..." >/dev/stderr 2>/dev/null || true
  fi

  if [ -n "${REFRESH_RATE:-}" ] && command -v go_to_sleep >/dev/null 2>&1; then
    go_to_sleep || true
  else
  echo "" > /sys/class/rtc/rtc1/wakealarm
  echo "+300" > /sys/class/rtc/rtc1/wakealarm
  echo mem > /sys/power/state
  fi
}

trap cleanup EXIT

source ./utils.sh
source ./config.sh

# Constants
SETUP_RETRY_DELAY=60
API_RETRY_DELAY=30
DOWNLOAD_RETRY_DELAY=60
CLEAR_DELAY=2
DISPLAY_DELAY=2
TMP_DIR="/tmp/trmnl-kindle"

# Initialize
mkdir -p "$TMP_DIR"
kill_services
eips_debug "MAC: $DEVICE_MAC"
enable_wifi
set_time

# Setup phase: Get API credentials
setup_device() {
  if [ -n "$API_KEY" ] && [ -n "$FRIENDLY_ID" ] && [ -n "$DEVICE_MAC" ]; then
    return 0  # Already configured
  fi
  
  eips_debug "Running device setup..."
  DEVICE_MAC=$(get_kindle_mac)
  sed -i "s/^DEVICE_MAC=.*/DEVICE_MAC=\"$DEVICE_MAC\"/" "./config.sh"
  
  RESPONSE="$(./xh get "${BASE_URL}/api/setup" \
    "ID:$DEVICE_MAC" \
    "Model-ID:amazon_kindle_7" \
    "User-Agent:trmnl-kindle4/$FIRMWARE_VERSION")"
  
  # Simple JSON extraction with fallback
  API_KEY=$(echo "$RESPONSE" | sed -n 's/.*"api_key": *"\([^"]*\)".*/\1/p')
  FRIENDLY_ID=$(echo "$RESPONSE" | sed -n 's/.*"friendly_id": *"\([^"]*\)".*/\1/p')
  
  if [ -z "$API_KEY" ] || [ -z "$FRIENDLY_ID" ]; then
    eips_debug "Setup failed, retrying in ${SETUP_RETRY_DELAY}s..."
    sleep "$SETUP_RETRY_DELAY"
    setup_device  # Recursive retry
    return $?
  fi
  
  sed -i "s/^API_KEY=.*/API_KEY=\"$API_KEY\"/" "./config.sh"
  sed -i "s/^FRIENDLY_ID=.*/FRIENDLY_ID=\"$FRIENDLY_ID\"/" "./config.sh"
  eips_debug "Setup complete"
}

# Extract filename with fallback logic
get_filename() {
  local url="$1"
  local filename
  
  # Try from URL path, then add .png if needed
  filename=$(echo "$url" | sed -n 's/.*\/\([^?/]*\)\?.*/\1/p')
  [ -z "$filename" ] && filename="display.png"
  
  case "$filename" in
    *.png) echo "$filename" ;;
    *) echo "${filename}.png" ;;
  esac
}


# Main display loop
main_loop() {
  while true; do
    # Debug mode screen clear
    [ "$DEBUG_MODE" = true ] && eips -c && sleep 1
    
    enable_wifi
    
    # Get device metrics
    BATTERY_VOLTAGE=$(get_kindle_voltage)
    RSSI=$(get_kindle_rssi)
    eips_debug "Battery: ${BATTERY_VOLTAGE}V | RSSI: ${RSSI}"
    
    # Request display data
    RESPONSE=$(./xh get "${BASE_URL}/api/display" \
      "ID:$DEVICE_MAC" \
      "Access-Token:$API_KEY" \
      "Battery-Voltage:$BATTERY_VOLTAGE" \
      "RSSI:$RSSI" \
      "FW-Version:$FIRMWARE_VERSION" \
      "Refresh-Rate:$REFRESH_RATE" \
      "User-Agent:trmnl-kindle4/$FIRMWARE_VERSION") || {
      eips_debug "API error, retrying in ${API_RETRY_DELAY}s..."
      sleep "$API_RETRY_DELAY"
      continue
    }
    
    [ -z "$RESPONSE" ] && {
      eips_debug "No JSON response, retrying in ${API_RETRY_DELAY}s..."
      sleep "$API_RETRY_DELAY"
      continue
    }
    
    # Parse response
    IMAGE_URL=$(echo "$RESPONSE" | sed -n 's/.*"image_url": *"\([^"]*\)".*/\1/p' | sed 's|\\/|/|g')
    FILENAME=$(echo "$RESPONSE" | sed -n 's/.*"filename": *"\([^"]*\)".*/\1/p')
    REFRESH_RATE=$(echo "$RESPONSE" | sed -n 's/.*"refresh_rate": *\([0-9]*\).*/\1/p')
    sed -i "s/^REFRESH_RATE=.*/REFRESH_RATE=\"$REFRESH_RATE\"/" "./config.sh"
    
    [ -z "$IMAGE_URL" ] && {
      eips_debug "No image_url in response, retrying in ${API_RETRY_DELAY}s..."
      sleep "$API_RETRY_DELAY"
      continue
    }
    
    eips_debug "Image: ${IMAGE_URL}" | cut -c1-80
    IMAGE_PATH="$TMP_DIR/$FILENAME"
    
    ./xh -o "$IMAGE_PATH" get "$IMAGE_URL" \
      "User-Agent:trmnl-kindle4/$FIRMWARE_VERSION" \
      "ID:$DEVICE_MAC" \
      "Access-Token:$API_KEY" || {
      eips_debug "Download failed, retrying in ${DOWNLOAD_RETRY_DELAY}s..."
      sleep "$DOWNLOAD_RETRY_DELAY"
      continue
    }
    
    [ ! -s "$IMAGE_PATH" ] && {
      eips_debug "Empty file, retrying in ${DOWNLOAD_RETRY_DELAY}s..."
      sleep "$DOWNLOAD_RETRY_DELAY"
      continue
    }
    
    eips_debug "Image ready"
    
    # Display image
    eips -c
    sleep "$CLEAR_DELAY"
    eips -g "$IMAGE_PATH"
    sleep "$DISPLAY_DELAY"
    rm -f "$IMAGE_PATH"
    
    eips_debug "Sleeping ${REFRESH_RATE}s..."
    go_to_sleep
  done
}

# Run
setup_device
main_loop
