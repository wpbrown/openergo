#!/usr/bin/env bash
set -Eeuo pipefail
versions=(0.4.0~rc1 0.4.0~rc2 0.4.0~rc10 0.4.0 0.4.1~rc1)
previous=${versions[0]}
for next in "${versions[@]:1}"; do
	dpkg --compare-versions "$previous-1" lt "$next-1"
	for release in 44 45; do
		[[ $(rpm --eval "%{lua:print(rpm.vercmp('$previous-1.fc$release','$next-1.fc$release'))}") == -1 ]]
	done
	[[ $(vercmp "${previous/\~/}-1" "${next/\~/}-1") == -1 ]]
	previous=$next
done
