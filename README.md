# 5w-bluelink-tethering

Hyundai Gen5W의 기존 무선 CarPlay AP와 일반 인터넷 공유가 승인된 셀룰러 업스트림을 사용해 comma four에 표준 Wi-Fi 연결을 제공하는 독립 NEMESIS 패키지 프로젝트다.

현재 단계는 소스 기준선 조사와 읽기 전용 진단 개발이다. 실차 인수 현황은 검증 문서에서 확인할 수 있다.

- [제품 요구사항](docs/requirements.md)
- [업스트림 기준선과 근거](docs/upstream.md)
- [아키텍처 결정](docs/architecture.md)
- [개발 로드맵과 인수 게이트](docs/validation.md)
- [차량 진단 범위 및 권한 모델](docs/privileged-diagnostics.md)
- [차량 방문 보고서 JSON 스키마 v2](docs/schema/diagnostics-v2.json) ([0.2.0 스키마 v1](docs/schema/diagnostics-v1.json))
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

빌더는 APK 서명, API 19 지원, 앱 ID 및 Launch Activity를 확인하고 APK와 저장소의 고정 진단 수집기를 내부 NEMESIS 패키지에 넣는다. 동일 APK와 수집기를 입력하면 동일한 USB ZIP을 생성한다. 결과물은 읽기 전용 진단의 실차 검증에 사용한다.

## 최초 실차 진단

1. 정차 상태에서 0.3.0 ZIP을 USB 루트에 풀고, NEMESIS Manager에서 **Bluelink Tethering Diagnostics**를 설치하거나 업데이트한 뒤 **Launch**를 누른다.
2. 아래 단계에 해당하는 상태를 만든 뒤 선택 메뉴에서 같은 단계를 고르고 **Capture selected phase**를 누른다. 완료 후 다음 단계로 이동한다.

   | 단계 | 차량과 단말 상태 |
   | --- | --- |
   | `initial` | 무선 CarPlay와 comma four가 연결되기 전 |
   | `carplay_connected` | 무선 CarPlay 연결을 확인한 직후 |
   | `comma_wifi_attempt` | comma four에서 차량 Wi-Fi 연결을 시도한 직후. 성공과 실패 모두 캡처 |
   | `simultaneous` | CarPlay와 comma four가 동시에 연결된 상태가 확인됐을 때 |

3. 저장된 캡처 목록에서 결과를 확인한 뒤 **Export JSON**을 눌러 USB 문서 제공자를 선택한다. 동시 연결이 성립하지 않으면 연결 시도 캡처를 보존한다. USB 선택지가 없으면 앱에 남은 캡처를 삭제하지 않는다.

보고서는 `schema_version=2`와 `captures` 배열을 사용한다. 캡처마다 UUID, 단계, 생성 시각과 항목별 결과를 저장한다. 익명 별칭은 한 캡처 안에서 관계를 보존하며, 단계 비교에서는 상태와 정책 구조를 비교한다. 같은 별칭을 서로 다른 캡처의 동일 단말로 해석할 수 없다. 스키마를 확인한 실차 내보내기를 `tests/fixtures/diagnostics-v2-<case>.json`으로 저장하면 기존 테스트에서 재사용할 수 있다.
