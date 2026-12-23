#!/bin/bash
# codesign, trying again when Apple's timestamp server doesn't answer, which would
# otherwise stop a whole release. Takes codesign's own arguments. Anything else that goes
# wrong fails at once.
wait=${SIGN_WAIT:-15} # seconds before the second try, then twice as long each time
for try in 1 2 3 4 5; do
	said=$(codesign "$@" 2>&1)
	result=$?
	[ -n "$said" ] && echo "$said" >&2
	[ $result -eq 0 ] && exit 0
	echo "$said" | grep -Eqi 'timestamp was expected|timestamp service is not available' || exit $result
	[ $try -eq 5 ] && break
	echo "Apple's timestamp server didn't answer (try $try of 5). Trying again in $wait seconds." >&2
	sleep "$wait"
	wait=$((wait * 2))
done
echo "Apple's timestamp server didn't answer after 5 tries. Run this again later." >&2
exit $result
