# 5w-bluelink-tethering

Hyundai Gen5W의 기존 무선 CarPlay AP와 일반 인터넷 공유가 승인된 셀룰러 업스트림을 사용해 comma four에 표준 Wi-Fi 연결을 제공하는 독립 NEMESIS 패키지 프로젝트다.

현재 단계는 소스 기준선 조사와 읽기 전용 진단 개발이다. 실차 인수 현황은 검증 문서에서 확인할 수 있다.

- [제품 요구사항](docs/requirements.md)
- [업스트림 기준선과 근거](docs/upstream.md)
- [아키텍처 결정](docs/architecture.md)
- [개발 로드맵과 인수 게이트](docs/validation.md)
- [comma four 클라이언트 검증](docs/client.md)

## 개발 호스트 진단

```sh
python3 src/network_snapshot.py
python3 -m unittest discover -s tests -v
```

스냅샷은 호스트에서 확인할 수 있는 네트워크 관측값을 JSON으로 출력한다. 기본 출력에서 주소를 제외하며 `--include-addresses`를 사용하면 민감한 네트워크 식별 정보가 포함될 수 있다. 이 명령은 개발 호스트에서만 사용한다.

## Android 진단 패키지 빌드

[Android 빌드 안내](android/README.md)에 따라 콘솔 APK를 빌드한다. Android SDK Build Tools에서 `apksigner`와 `aapt`를 제공하는 디렉터리를 지정한다.

```sh
mkdir -p dist
python3 tools/build_nemesis_usb.py \
  --apk android/app/build/outputs/apk/debug/app-debug.apk \
  --build-tools "$ANDROID_HOME/build-tools/35.0.0" \
  --output dist/bluelink-diagnostics-usb.zip
```

빌더는 APK 서명, API 19 지원, 앱 ID 및 Launch Activity를 확인하고 USB용 `NEMESIS.data`와 내부 NEMESIS 패키지를 생성한다. 동일 APK를 입력하면 동일한 ZIP을 생성한다. 결과물은 읽기 전용 진단의 실차 검증에 사용한다.

실차 인수 시험에서는 ZIP을 USB 루트에 풀어 `NEMESIS.data`와 `packages/`가 같은 위치에 있도록 한다. 차량 화면에서 설치를 확인한 뒤 NEMESIS Manager의 My Packages에서 **Bluelink Tethering Diagnostics**를 선택하고 **Launch**를 누른다. 진단 화면의 내보내기에서 USB가 선택지로 표시되는지도 확인한다.

진단 앱의 JSON 파일에는 화면에 표시된 네트워크 주소가 포함될 수 있다. 차량 콘솔 화면의 관측값과 호스트 CLI의 기본 주소 가림 설정은 서로 독립적이다.
