#!/bin/bash
# Prints the weather for the city typed after "wx" as a list. "filter": "script" means
# typing another city while the list is open runs this again with that city.

# Letters, digits, spaces, commas, dots and dashes only, so the city can't break the
# URL or the JSON below.
city=$(printf '%s' "$1" | tr -cd '[:alnum:] ,.-')
if [ -z "$city" ]; then
  echo '{"items": [{"title": "Type a city", "icon": "magnifyingglass"}], "filter": "script"}'
  exit 0
fi
query=${city// /+}

# Place | conditions | temperature | feels like | wind | humidity | rain
line=$(curl -fsS --max-time 10 "https://wttr.in/${query}?format=%l|%C|%t|%f|%w|%h|%p") || {
  echo "Couldn't reach wttr.in" >&2
  exit 1
}
IFS='|' read -r place conditions temp feels wind humidity rain <<< "$line"
conditions=$(echo $conditions) # Trim the spaces wttr.in pads it with.
url="https://wttr.in/${query}"

# Escapes backslashes and quotes for JSON strings.
esc() { local s=${1//\\/\\\\}; printf '%s' "${s//\"/\\\"}"; }

item() { # title subtitle icon copy
  set -- "$(esc "$1")" "$(esc "$2")" "$3" "$(esc "$4")"
  printf '{"title": "%s", "subtitle": "%s", "icon": "%s", "actions": [{"title": "Open Forecast", "open": "%s"}, {"title": "Copy", "copy": "%s"}]}' \
    "$1" "$2" "$3" "$url" "$4"
}

printf '{"filter": "script", "items": ['
item "$temp, $conditions" "$place" "thermometer.medium" "$place: $temp, $conditions"; printf ','
item "Feels like $feels" "Temperature with wind and humidity" "figure.walk" "Feels like $feels"; printf ','
item "Wind $wind" "Speed and direction" "wind" "Wind $wind"; printf ','
item "Humidity $humidity" "Relative humidity" "humidity" "Humidity $humidity"; printf ','
item "Rain $rain" "Expected in the next hours" "cloud.rain" "Rain $rain"
printf ']}\n'
