#!/bin/zsh
cd "${0:A:h}" || exit 1
python3 tools/devices.py list || exit 1
read "device_id?해지할 기기 ID를 입력하세요. 종료하려면 Return: "
[[ -z "$device_id" ]] && exit 0
python3 tools/devices.py revoke -- "$device_id" || exit 1
read "?마치려면 Return을 누르세요."
