#!/bin/bash
# A one-file extension: drop it in ~/Library/Application Support/Hop/Extensions/,
# make it executable (chmod +x hello.sh) and turn it on in Hop's Settings.
#
# @hop.name Say Hello
# @hop.subtitle Greets you, or whoever you name
# @hop.symbol hand.wave.fill
# @hop.color orange
# @hop.optionalArgument name
# @hop.output toast

echo "Hello, ${1:-there}! 👋"
