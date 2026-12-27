#!/bin/zsh
cd "${0:A:h}" || exit 1
read "label?등록할 iPad 이름: "
iface=$(/sbin/route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
guess=$(/usr/sbin/ipconfig getifaddr "${iface:-en0}" 2>/dev/null)
read "addr?같은 Wi-Fi에서 사용할 Mac의 사설 IPv4 주소 [${guess}]: "
python3 tools/devices.py issue --host "${addr:-$guess}" --reveal -- "$label" || exit 1
echo 'Finder에서 선택된 파일을 iPad로 보내고, 위 암호는 별도로 전달하세요.'
read "?마치려면 Return을 누르세요."
