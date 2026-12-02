# comma four 클라이언트 검증

Zoompilot 저장소는 sunnypilot과 openpilot을 기반으로 하며 Sunnylink를 원격 접근에 사용한다고 설명한다. 설치된 Zoompilot 커밋과 AGNOS 이미지 버전은 아직 확보되지 않았다. [Zoompilot 저장소](https://github.com/zoompilot/zoompilot)

commaai의 네트워크 스택 변경 논의에서는 NetworkManager 구현과 대체 Wi-Fi 구현을 다루고, Wi-Fi와 LTE 간 라우팅 우선순위를 별도 요구사항으로 둔다. 따라서 AGNOS라는 이름만으로 DHCP 클라이언트, DNS 백엔드 또는 인터넷 도달성 검사 방식을 확정할 수 없다. [commaai Wi-Fi 스택 이슈](https://github.com/commaai/openpilot/issues/37752)

실차 인수에서는 설치된 Zoompilot 리비전과 AGNOS 이미지 버전을 먼저 기록한다. 차량 SSID를 표준 설정 화면에서 선택하고 연결한다. 승인 단말에 대해 DHCP 주소, 게이트웨이, DNS, 실제 HTTPS와 Sunnylink 상태를 각각 확인한다. Wi-Fi 경로를 검증할 때는 클라이언트 내장 LTE나 다른 네트워크로 성공한 결과를 배제할 수 있는 증거가 필요하다. 재연결 후에도 수동 IP 설정과 추가 프로그램 없이 같은 결과가 나와야 한다.

## 공개 AGNOS 비교 기준

AGNOS 빌더의 공개 커밋 `80a7ead0292c317c3df7e8eceb94e87dfafbad05`에서는 NetworkManager에 keyfile 플러그인과 systemd-resolved를 지정한다. 셀룰러 인터페이스는 NetworkManager 관리에서 제외한다. 빌드 스크립트는 NetworkManager와 netplan의 연결 데이터를 사용자 데이터 영역에 남긴다. 이 커밋은 비교 기준이며 사용자 장치의 이미지와 대응 관계를 확인하지 못했다. Wi-Fi DHCP 임대 처리 및 인터넷 도달성 판정은 설치 빌드를 확인한 뒤 추가 분석한다. [NetworkManager.conf](https://github.com/commaai/agnos-builder/blob/80a7ead0292c317c3df7e8eceb94e87dfafbad05/userspace/root/etc/NetworkManager/NetworkManager.conf#L1-L11) · [readonly_setup.sh](https://github.com/commaai/agnos-builder/blob/80a7ead0292c317c3df7e8eceb94e87dfafbad05/userspace/readonly_setup.sh#L12-L15)
