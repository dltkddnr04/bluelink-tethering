# Android 콘솔 진단

최소 API 19(Android 4.4 / KitKat)를 지원하고 API 35를 기준으로 컴파일하는 독립 Java Android 앱입니다. Android 연결 상태의 개괄적인 정보를 읽으며, 백그라운드 워커에서 고정 명령을 사용하여 설치된 NEMESIS 수집기를 호출합니다. 네트워크를 구성하거나 연결성 탐사를 수행하지 않고 원시 주소를 읽거나 숨겨진 Android API를 사용하지도 않습니다. 대상 API 28은 사이드로딩하는 차량 콘솔 앱의 기존 동작을 유지하기 위한 것입니다. Google Play로 배포하지 않습니다.

앱 ID는 `com.nemesis.bluelinktethering`이고 런처 구성요소는 `com.nemesis.bluelinktethering/.MainActivity`입니다. NEMESIS 패키지 메타데이터는 `kind=apk`, `package=com.nemesis.bluelinktethering` 및 위의 명시적인 구성요소를 사용할 수 있습니다. Gradle 빌드 후 예상 디버그 APK는 `app/build/outputs/apk/debug/app-debug.apk`입니다.

매니페스트는 `ACCESS_NETWORK_STATE`만 요청합니다. 수집기는 고정 설치 스크립트 경로 `/data/nemesis/apps/5w.bluelink.tethering/bin/diagnose.sh`를 사용하여 `/system/xbin/nemesis root -c`를 통해서만 호출합니다. 사용자, UI, Intent 또는 환경 인수는 없습니다. UI는 길이가 제한된 줄 단위 JSON(`id`, `source`, `status`, `summary`)을 검증하고 주소, MAC, SSID 및 자격 증명으로 추정되는 세부 정보를 생략합니다. 상태 값은 `ok`, `unsupported`, `permission_denied`, `failed`입니다. 실행 시간은 120초로 제한하며 수집기 완료 마커가 필요합니다. AP 소유권, 연결 클라이언트 목록, DHCP 임대 및 업스트림 공유 승인 여부는 공개 Android API로 확인할 수 없음을 명시적으로 보고합니다.

앱은 작업자가 명시적인 캡처에 `initial`, `carplay_connected`, `comma_wifi_attempt`, `simultaneous` 중 하나의 라벨을 지정할 수 있도록 합니다. 앱 전용 파일 디렉터리에 UUID 캡처 ID, UTC 타임스탬프 및 검증된 검사 행을 포함하는 캡처를 최대 16개 보존합니다. UI에서 저장된 캡처를 탐색할 수 있으며 이력 한도를 초과하여 수집하려면 명시적으로 삭제해야 합니다. 전용 저장소 오류는 상태 줄에 표시합니다. 내보내기는 Android의 `ACTION_CREATE_DOCUMENT` 선택기를 사용하여 선택한 대상에 `{schema_version:2,captures:[{capture_id,phase,generated_at,checks:[...]}]}`를 기록합니다. 차량이 문서 제공자를 통해 USB 드라이브를 노출하는지는 실기기 검증 항목으로 남아 있습니다.

수집기 출력은 실행당 512 KiB로 제한하며 Android 파서는 최대 1,400개의 검사 행을 허용합니다. Android 5.0 이상에서 프레임워크 검사는 네트워크별 스냅샷 내부 ID, 숫자 인터페이스 인덱스 및 허용 목록에 포함된 전송 방식·능력 플래그를 추가합니다. 인터페이스 이름은 로컬에서 ifindex를 확인하는 데만 사용하며 출력하지 않습니다. 이전 Android 버전은 해당 네트워크 세부 정보가 지원되지 않음을 명시적으로 표시합니다.

플랫폼 35를 포함하는 Android SDK를 사용해 이 디렉터리에서 빌드합니다.

```sh
./gradlew assembleDebug
```
