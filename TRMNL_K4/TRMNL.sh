#!/bin/sh
source ./utils.sh
source ./config.sh


#fw-version header, static
FIRMWARE_VERSION="0.0.1"
MAC=$(get_kindle_mac)
WIFI_INTERFACE="wlan0"
BATTERY_PERCENT="$(get_kindle_battery)"
USER_AGENT="trmnl-kindle4/$FIRMWARE_VERSION"
TMP_DIR="/tmp/trmnl-kindle"
# Size of th kindle *Currently not used*
WIDTH=$(get_kindle_height)
HEIGHT=$(get_kindle_width)
ROTATION=90
# Default Refresh Rate, will be overriden, dynamic
REFRESH_RATE=60

# Temporary folder to hold downloaded files
mkdir -p "$TMP_DIR"

#kill all unneeded services to save energy
#manual reboot (long press) needed to restore these
kill_services

#enable wifi and wait for connection
eips_debug "MAC: $MAC"
enable_wifi
#Set time via ntp pool.ntp.org
set_time
#Log start to server
server_log INFO "Device started"


while true; do

  # Clear the screen only if in debug mode, otherwise clear right before displaying the image
  if [ "$DEBUG_MODE" = true ]; then
    eips -c
    sleep 1
  fi

  enable_wifi

  BATTERY_PERCENT=$(get_kindle_battery)
  eips_debug "Battery: $BATTERY_PERCENT"
  
  RSSI=$(get_kindle_rssi)
  eips_debug "RSSI: $RSSI"
  
  RESPONSE="$(
    ./xh get "${BASE_URL}/api/display" \
      "id:$MAC" \
      "access-token:$API_KEY" \
      "battery-percent:$BATTERY_PERCENT" \
      "rssi:$RSSI" \
      "user-agent:$USER_AGENT"
  )"


  # If no response, display error and retry
  if [ -z "$RESPONSE" ]; then
    eips_debug "Error: No JSON response."
    eips_debug "Retry in 60s..."
    sleep 30
    continue
  fi

  # Show part of the JSON in debug (trim if it's too long)
  SHORT_JSON="$(echo "$RESPONSE" | cut -c1-160)"
  eips_debug "JSON: ${SHORT_JSON}..."

  # 3) Parse JSON (naive sed approach)
  IMAGE_URL=$(echo "$RESPONSE" | sed -n 's/.*"image_url":"\([^"]*\)".*/\1/p' | sed 's|\\/|/|g')
  eips_debug "ORIGINAL_URL: ${IMAGE_URL}"

  REFRESH_RATE=$(echo "$RESPONSE" | sed -n 's/.*"refresh_rate":\([^,}]*\).*/\1/p')
  [ -z "$REFRESH_RATE" ] && REFRESH_RATE="60"

  # Quick check for missing URL
  if [ -z "$IMAGE_URL" ]; then
    eips_debug "Error: Unable to parse image_url from JSON."
    eips_debug "Continue in 60s..."
    sleep 30
    continue
  fi

  # --- Extract filename directly from the top-level JSON field if present ---
  FILENAME=$(echo "$RESPONSE" | sed -n 's/.*"filename":"\([^"]*\)".*/\1/p')

  # If the JSON has no "filename" field or is empty, try extracting from the URL
  if [ -z "$FILENAME" ]; then
    # Try to get filename from URL path
    FILENAME=$(echo "$IMAGE_URL" | sed -n 's/.*\/\([^?/]*\)\?.*/\1/p')
    # If that fails too, use default
    [ -z "$FILENAME" ] && FILENAME="display.png"
  fi

  # Make sure it ends with .png for eips
  case "$FILENAME" in
    *.png) : ;;
    *) FILENAME="${FILENAME}.png" ;;
  esac

  eips_debug "Parsed URL: $IMAGE_URL"
  eips_debug "Parsed File: $FILENAME"
  eips_debug "Refresh: ${REFRESH_RATE}s"

  # 4) Download the image via the proxy endpoint using POST with full JSON
  IMAGE_PATH="$TMP_DIR/$FILENAME"
  eips_debug "Downloading image..."

  # Download the image directly from IMAGE_URL
  ./xh -o "$IMAGE_PATH" get "$IMAGE_URL" "user-agent:$USER_AGENT" "access-token:$API_KEY"

  # Check download success
  if [ ! -s "$IMAGE_PATH" ]; then
    eips_debug "Error: Download failed!"
    eips_debug "Continue in 60s..."
    sleep 60
    continue
  fi

  eips_debug "Image downloaded OK."
  # 6) Print full URL & filename below the displayed image only if debug mode is on
  eips_debug "URL: $IMAGE_URL"
  eips_debug "File: $IMAGE_PATH"  
  eips_debug "Clearing screen to show image..."


  # 5) Display the downloaded image
  # Always clear screen before showing the image
  eips -c
  eips -c
  sleep 2
  eips -g "$IMAGE_PATH"
  sleep 2
  rm -f "$IMAGE_PATH"

  # Optional: show how long we will sleep (only in debug mode)
  eips_debug "Sleeping for $REFRESH_RATE seconds..."
  #sleep "$REFRESH_RATE"
  go_to_sleep


done
