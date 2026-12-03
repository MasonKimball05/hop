#!/bin/bash
# Prints every emoji below as a list item. Hop filters them as you type ("filter": "hop",
# the default), Return pastes the emoji into the app you were using, ⌘K copies it.

emoji=(
  "😀|grinning face|happy smile"
  "😂|face with tears of joy|laugh lol"
  "🥲|smiling face with tear|bittersweet"
  "😍|heart eyes|love"
  "🤔|thinking face|hmm wonder"
  "🙃|upside down face|silly sarcasm"
  "😎|smiling face with sunglasses|cool"
  "😭|loudly crying face|sad sob"
  "😴|sleeping face|tired zzz"
  "🤯|exploding head|mind blown"
  "🥳|partying face|celebrate birthday"
  "😬|grimacing face|awkward yikes"
  "👍|thumbs up|yes ok approve"
  "👎|thumbs down|no disapprove"
  "👏|clapping hands|applause bravo"
  "🙏|folded hands|please thanks pray"
  "💪|flexed biceps|strong"
  "👀|eyes|look watching"
  "🤝|handshake|deal agree"
  "✌️|victory hand|peace"
  "❤️|red heart|love"
  "🔥|fire|lit hot"
  "✨|sparkles|magic new"
  "🎉|party popper|celebrate tada"
  "✅|check mark button|done yes"
  "❌|cross mark|no wrong"
  "⚠️|warning|caution"
  "💡|light bulb|idea"
  "🚀|rocket|launch ship"
  "🐛|bug|insect error"
  "☕️|hot beverage|coffee tea"
  "🍕|pizza|food"
  "🐇|rabbit|hare hop bunny"
  "🌱|seedling|plant grow"
  "☀️|sun|sunny weather"
  "🌧️|cloud with rain|rainy weather"
  "📌|pushpin|pin important"
  "📅|calendar|date"
  "⏰|alarm clock|time wake"
  "💯|hundred points|perfect"
)

printf '{"items": ['
first=1
for entry in "${emoji[@]}"; do
  IFS='|' read -r char name words <<< "$entry"
  [ $first -eq 1 ] || printf ','
  first=0
  printf '{"title": "%s  %s", "subtitle": "%s", "icon": "face.smiling", "actions": [{"title": "Paste Emoji", "paste": "%s"}, {"title": "Copy Emoji", "copy": "%s"}]}' \
    "$char" "$name" "$words" "$char" "$char"
done
printf ']}\n'
