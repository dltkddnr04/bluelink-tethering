# 공개 업스트림 조사: 패키지 수명주기와 무선 공존

공개 저장소의 지정 태그와 배포 아카이브를 기준으로 검토했다. 아래 태그는 요청된 설치 기준 버전이다. clone의 최신 `HEAD`는 비교용 선례일 뿐, 차량에 설치된 코드의 증거로 쓰지 않았다. `Known`은 해당 태그 소스가 직접 보여 주는 동작, `vehicle-only`는 특정 차량·제보·시험으로 한정된 확인, `Hypothesis`는 소스 주석도 추정이라고 밝히거나 런타임 근거가 빠진 부분이다. 공개 저장소 문서의 차량 시험 주장을 독립 재현한 것은 아니다.

## 기준점과 식별

| 구성요소 | 설치 기준 태그 → 커밋 | clone HEAD (비교만) | 판별 |
|---|---|---|---|
| NEMESIS | `v1.16.9` → `809e966ecdda4d6483ed8188fa80e84a95a5e458` | `37d7e39d06d37e8cbca37504a571c0f8f4c1e48f` | 요청된 패키지 매니저 기준. HEAD는 1.16.9 이후 패키지 구조를 분리하는 변경을 포함하므로 설치 증거가 아님. [`pkg.c` v1.16.9](https://github.com/xwtk/hmg_nemesis/blob/v1.16.9/NEMESIS%20Source/native/pkg.c#L647-L715) |
| HMG-API | `v1.0.2` → `180185de2c57afb2cca4858d0be7828e8f1051d6` | `a8b4bb2e0248c65fd85952273a24c9ac85518d6f` | 기준 런타임/엔진 태그. HEAD의 동작을 1.0.2에 소급하지 않음. [`Engine.java` v1.0.2](https://github.com/Open-HMG/HMG-API/blob/v1.0.2/core/runtime/java/hmgapi/engine/Engine.java#L20-L46) |
| Korea Projection | `v1.8.0` → `a0978573558a36a9af588edc204fb0b16cd48031` | `e3ef4fd31e7b05e3bbf378eb31fc9a4956e9fc52` | 기준 패키지 소스. HEAD는 1.8.2 계열(현 `NEMESIS.data`의 `package-version=1.8.2`)이며, 1.8.0 근거로 사용하지 않음. [`v1.8.0 NEMESIS.data`](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/NEMESIS.data#L1-L34) |
| HKG 5W USB WLAN | 비교용 `v2.0.10` → `094162a5ac1132f7c9829c311251cff7eee6d1cd` | `094162a5ac1132f7c9829c311251cff7eee6d1cd` | HEAD README/구현은 프로젝트의 현재 설명·구현 선례로만 인용. 설치 여부·차량 상태를 입증하지 않음. [`README.md`](https://github.com/GRT47/HKG_5W_USB_Wlan/blob/094162a5ac1132f7c9829c311251cff7eee6d1cd/README.md#L1-L20) |

요청 버전의 배포 zip 세 개도 `/tmp/5w-upstreams/releases/`에 내려받아 SHA-256을 계산했다. 각각 게시된 릴리스 asset digest와 일치했다. 이는 **다운로드한 archive가 해당 공개 asset과 동일한 바이트**라는 확인이며, 차량의 설치 파일이 이 archive와 동일하다는 증거는 아니다.

| 공개 archive | SHA-256 (asset digest와 일치) |
|---|---|
| `korea.projection-1.8.0.zip` | `62114f0a0abb0a1867087523f38fa7b0bc21d6f806b46e2816572c33eae07400` |
| `hmgapi-1.0.2-nemesis-package.zip` | `ba2d7302139373fd815841573b9ebcce71224f4d80f3b01ccdc6f819288f4c55` |
| `nemesis-update-1.16.9.zip` | `373d60ac29669056db7d1384951870c5f999efb9be7af4795b85cc1c022f8e7e` |

Korea Projection 1.8.0 배포 ZIP 안의 `wireless-carplay-aa.zip`도 압축 해제해 확인했으며, SHA-256 `6e95defd2841db9d2fe881a903b8256fbef02890a333721da6a801f87cb8f1a6`가 v1.8.0 태그의 해당 Git blob과 일치했다. 따라서 공개 패키지 archive 내부 모드는 아래 소스와 byte-identical이다. 이것 역시 차량에 설치된 모드와의 동일성은 확인하지 않는다.

**KPWCPAA 2.4.9 식별:** `KPWCPAA`는 Korea Projection에 포함된 무선 모드 구성요소다. 대응 소스는 아래 포크 기준에 기록했다. Korea Projection 저장소는 배포 zip `nemesis-pkg/korea.projection/hmgapi/wireless-carplay-aa.zip`을 한국차용 모드로 설명하고, `v1.8.0` 대응표에서 모드 버전을 **2.4.9**로 명시한다. 패키지 서비스도 `MOD_VER=2.4.9`로 기록한다([`svc/hotspot.sh`, 2832–2836행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/svc/hotspot.sh#L2832-L2836)). 따라서 여기서는 “KPWCPAA 2.4.9”를 이 zip의 이름으로 해석한다. [`hmgapi-mod/README.md` v1.8.0, 1–14·61–79행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/hmgapi-mod/README.md#L1-L14), [`NOTICE.md`, 10–20행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/NOTICE.md#L10-L20)도 근거다. README는 원형이 HMG-API v1.0.2의 모드 2.1.0이며, Korea Projection 1.5.7부터 Java 코드가 포크에서 달라졌다고 밝힌다. 그러므로 모드 자체를 “HMG-API 업스트림 2.4.9”라고 부르지는 않는다.

Korea Projection 배포 ZIP의 `NEMESIS.data`, `svc/hotspot.sh`, `scripts/post.sh`, `scripts/preun.sh`도 `v1.8.0`의 대응 파일과 바이트 단위로 일치했다.

## 확인된 구조와 정상 인터페이스

### NEMESIS 패키지 수명주기

- NEMESIS 1.16.9 `pkg.c`는 제거 때 서비스를 먼저 중단하고 `preuninstall`을 실행한 뒤 앱 제거, 서비스 등록 해제, `postuninstall`, 패키지 디렉터리 삭제 순으로 처리한다(647–680행). `preuninstall` 실패 시 강제 옵션이 없으면 서비스 재기동 후 실패로 끝낸다.
- NEMESIS Manager 1.16.9의 패키지 상세 화면은 `Launch`와 `Uninstall` 버튼을 제공한다. `Launch`는 `pkg-launch <id>`를 실행하고 그 스크립트 출력을 표시하며, `Uninstall`은 확인 UI를 거친다([`PackageActivity.java`, 13–56·59–71행](https://github.com/xwtk/hmg_nemesis/blob/v1.16.9/NEMESIS%20Source/manager/src/com/nemesis/manager/PackageActivity.java#L13-L71)). 이는 상태 화면 앱의 지원 수명주기 접점이다.
- 새 설치는 `preinstall` → 파일 복사 → APK 설치 → 서비스 등록/패키지 등록 → `postinstall` → 서비스 시작 순이다(683–715행). 따라서 훅은 명시된 패키지 수명주기 인터페이스다.
- v1.8.0 Korea Projection 메타데이터는 `postinstall=scripts/post.sh`, `preuninstall=scripts/preun.sh`, 서비스 `svc/hotspot.sh`, `mode=restart`를 선언한다([`NEMESIS.data`, 17–34행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/NEMESIS.data#L17-L34)). 즉, 해당 버전의 무선 서비스는 NEMESIS 서비스 매니저가 재시작형 서비스로 관리하도록 의도됐다.
- **업데이트 처리 주의:** NEMESIS 1.16.9의 `cmd_install --update` 경로는 구판 `preuninstall` → APK 제거 → `postuninstall` → 구판 폴더 삭제 후 신판 설치를 수행한다([태그 `pkg.c`, 851–889행](https://github.com/xwtk/hmg_nemesis/blob/v1.16.9/NEMESIS%20Source/native/pkg.c#L851-L889)). Korea Projection 1.8.0의 제거 훅은 staging에 동일 id가 있으면 업데이트로 보고 Wi-Fi 설정·백업을 남기고 종료한다([`preun.sh`, 47–62행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/scripts/preun.sh#L47-L62)). 훅/메타데이터가 실제 설치본과 같을 때의 예상 수명주기다.

### Korea Projection 핫스팟과 UI

- 서비스 주석은 순정 `setWifiApEnabledForConnectivity`가 동작하지 않는 관찰된 환경에서, NEMESIS 서비스가 Android 준비를 기다린 뒤 `hostapd`와 `dnsmasq`를 구동한다고 설명한다. 설정 출처는 순정 `softap.conf`; 기본 AP 주소는 `192.168.43.1`이다([`svc/hotspot.sh`, 1–10·36–54행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/svc/hotspot.sh#L1-L54)). 이 동작이 모든 현대·기아 헤드유닛에 공통이라는 근거는 없다.
- 서비스는 `wlan0`을 기본 인터페이스로 쓰고, `hostapd` 설정에서 `interface`, 카플레이 SSID, 채널, WPA2 설정을 적는다(47–55·304–327행). 화면 상태 확인/설정은 별도 앱과 `bin/status.sh`가 담당한다. 패키지 메타데이터는 앱 구성요소와 셸 앱을 함께 선언한다([`NEMESIS.data`, 21–34행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/NEMESIS.data#L21-L34)). UI의 모든 동작이 HMG-API 지원 인터페이스라는 뜻은 아니다.
- 서비스는 우리 `hostapd` 설정 경로와 자체 기록 PID로 소유한 AP/DHCP만 식별·중단하려고 하며, 순정 dnsmasq를 우리 것으로 세지 않도록 한다([`hotspot.sh`, 62–67·960–980행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/svc/hotspot.sh#L62-L67)). 순정 AP가 켜진 경우 확인되지 않은 차는 자체 AP를 멈추고 비켜 주며, 순정 CarPlay AP라고 식별하면 순정 경로로 넘어간다(602–635·1225–1244행). 이는 소스상 공존 정책이다. 모든 타사 패키지·모든 런타임 조합의 호환성 보증은 아니다.
- postinstall은 삭제 시 복구용 Wi-Fi 설정을 백업하고 상태 앱 설치를 시도한다([`post.sh`, 3–44행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/scripts/post.sh#L3-L44)). preuninstall은 소유한 서비스/파일/설정 정리, 앱 파일과 자체 HMG-API 모드 제거를 수행한다([`preun.sh`, 3–25·70–118행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/scripts/preun.sh#L3-L25)). 코드 주석은 특정 니로 시험에서 Wi-Fi를 껐다 켜면 USB/블루투스 프로젝션에 문제가 생겼다고 기록하며, Wi-Fi 토글 대신 기존 상태를 보존하려 한다(4–6행). 이는 해당 보고 차량 관찰이지 일반 법칙이 아니다.

### HMG-API의 공개 엔진 표면

- 1.0.2 `Engine.java`는 `engine plan`을 변경 예정·충돌·재시작을 쓰기 없이 보여주는 동작, `engine apply`를 계획 반영, `engine keep`/`recover`를 시험 적용 관리로 문서화한다(20–46행). 동일 파일은 파일 변경을 순정 기준으로 재구성하고, 충돌 시 병합하거나 거부하는 엔진 의도를 명시한다.
- `engine install`/`remove`는 모드 설치 목록 관리, `engine plan`/`apply`는 변경안 확인·반영 경로다(295–363행). Korea Projection은 자동 설정에서 HMG-API 1.0.2 이상을 요구하고 설치 후 계획 결과에 다른 변경이 없을 때만 `engine apply`를 호출한다고 명시한다([`hotspot.sh`, 3559–3568·3819–3833행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/svc/hotspot.sh#L3559-L3568)). 이 문서의 정상 인터페이스 판단은 이 공개 CLI와 패키지 훅/서비스 선언에 한정한다.
- Korea Projection preuninstall은 자기 모드임을 기록·한국차 빌드로 확인할 수 있을 때만 `engine remove` 후 `engine plan`을 검사하고 `engine apply`를 시도한다. 실패 시 HMG-API 앱에서 제거/적용하라는 안내를 남긴다([`preun.sh`, 70–106행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/scripts/preun.sh#L70-L106)). 패키지 삭제만으로 다른 작성자의 모드나 공유 지도까지 제거한다고 보면 안 된다.

### QuickBoot, 상주 서비스, 공존

- HMG-API 1.0.2 엔진이 문서화한 `recover`는 hmgapid 시작 시 미완료/시험 적용을 복구하는 기능이다(`Engine.java`, 20–30행). Korea Projection v1.8.0은 NEMESIS의 `mode=restart` 서비스로 핫스팟 감시를 올린다. 이 확인 범위에서는 **Korea Projection이 QuickBoot 시 별도 초기화/정리 훅을 등록한다는 근거를 찾지 못했다.**
- NEMESIS 저장소 HEAD의 QuickBoot 관련 설치/워치독 문서는 NEMESIS 자체 부팅 유지 동작을 설명하지만, 이는 `v1.16.9`의 Korea Projection 동작 또는 HMG-API 1.0.2 모드의 QuickBoot 대응을 증명하지 않는다. 따라서 “QuickBoot에서 서비스가 재시작된다/안 된다”는 주장은 설치 차량에서 확인할 항목이다.
- Korea Projection의 공존 구현 근거는 다른 hostapd 관찰 시 자체 AP 양보, 순정 카플레이 AP 감지 시 순정 경로 선택이다(앞 절). HMG-API 엔진은 모드 변경 간 충돌을 plan으로 제시·거부한다고 명시하지만, 이 사실만으로 무선 서비스 간 독점 조정이나 모든 Wi-Fi/DHCP 공존이 보장되지는 않는다.

## 특정 차 주장과 불확실성

| 분류 | 근거와 읽는 방법 |
|---|---|
| **Known (소스가 구현)** | Korea Projection v1.8.0은 `wlan0`에서 자체 `hostapd`와 `dnsmasq`를 사용하고, 프로세스/설정 경로를 구분해 순정 AP와 공존을 시도한다. HMG-API 1.0.2에는 plan/apply/install/remove 엔진 인터페이스가 있다. |
| **vehicle-only (저장소 저자의 시험/보고)** | 패키지 설명의 확인 차 목록, 지원 부품 검사, 니로의 Wi-Fi/USB/블루투스 상호작용, 캐스퍼 EV 대체 softap 경로 등은 해당 차량·펌웨어 관찰로 한정한다. 예를 들어 서비스 주석은 `/securedata/wifi/softap.conf` 대체 위치를 한 캐스퍼 EV 제보로 설명한다([`hotspot.sh`, 36–44행](https://github.com/StopDragon/korea-projection/blob/v1.8.0/nemesis-pkg/korea.projection/svc/hotspot.sh#L36-L44)). |
| **Hypothesis / 미확인** | QuickBoot 이후 실제 서비스 생존/재기동, 보지 못한 차량의 순정 호스트AP 동작, 각 HKG 동글/커널 조합에서의 간섭 없음, 사용자 설치본의 파일이 공개 태그와 같은지는 clone만으로 단정할 수 없다. |

HKG 저장소는 README에서 AP 모드로 차량 내 LTE 모뎀 연결을 USB Wi-Fi를 통해 공유하고, STA 모드에서는 외부 핫스팟/공유기 인터넷을 헤드유닛에 공급한다고 **프로젝트가 설명**한다. README는 독립 인터페이스 `rtwlan0`, DHCP 포트 분리, 순정 무선/텔레매틱스와 비충돌도 주장한다([`README.md`, 3·9–20행](https://github.com/GRT47/HKG_5W_USB_Wlan/blob/094162a5ac1132f7c9829c311251cff7eee6d1cd/README.md#L3-L20), [`ota/usbwifi-hotspot-daemon.sh`, 944–1047행](https://github.com/GRT47/HKG_5W_USB_Wlan/blob/094162a5ac1132f7c9829c311251cff7eee6d1cd/ota/usbwifi-hotspot-daemon.sh#L944-L1047)). Korea Projection의 같은 `v1.8.0` 패키지는 USB 동글 `wlan0` 지원 기능과 관련 HMG 모드 버전 2.4.9를 표시한다. 그러나 HKG HEAD 코드가 사용자 차량의 설치물이라는 증거, LTE 공유가 실제 차량에서 성공했다는 독립 시험, 또는 Korea Projection/AP와 HKG를 동시 사용해 검증했다는 증거는 발견하지 못했다. HKG의 README는 기능·지원 차종에 대한 **선례와 프로젝트 주장**일 뿐, 설치차 결과나 두 패키지의 호환성 보증은 아니다.

## 라이선스와 출처

- NEMESIS, HMG-API, Korea Projection의 각 저장소 루트 `LICENSE`는 AGPL-3.0 전문을 포함한다. Korea Projection `NOTICE.md`는 HMG-API, NEMESIS, BusyBox 등 포함·기반 부분의 출처와 별도 라이선스를 구분한다([NOTICE](https://github.com/StopDragon/korea-projection/blob/v1.8.0/NOTICE.md#L1-L43)).
- HKG clone에는 루트 `LICENSE`/`COPYING` 파일을 찾지 못했다. 따라서 이 조사에서는 HKG 저장소 전체의 라이선스를 특정하지 않는다. README만으로 라이선스 권리를 추정하지 않는다.
- 본 문서는 공개 소스의 정상 패키지/엔진 인터페이스와 선언된 공존 아키텍처만 비교한다. 취약점 악용, 페이로드, 재현 절차, 통신사/차량 제한 우회 방법은 다루지 않는다.

## AP 용량과 DHCP의 검증 기준

Korea Projection 1.8.0의 자체 AP 설정 템플릿은 최대 연결 단말 수를 5로 지정한다. 자체 DHCP 경로는 기본 게이트웨이와 DNS 옵션을 생략하도록 구성한다. 이 두 관찰은 해당 자체 AP 경로에 적용된다. 사용자 차량의 활성 AP가 순정이면 실제 용량과 DHCP 옵션은 별도로 확인해야 한다. SSID만으로 어느 경로인지 판별할 수 없다. [자체 AP 템플릿](https://github.com/StopDragon/korea-projection/blob/a0978573558a36a9af588edc204fb0b16cd48031/nemesis-pkg/korea.projection/svc/hotspot.sh#L292-L310) · [DHCP 구성](https://github.com/StopDragon/korea-projection/blob/a0978573558a36a9af588edc204fb0b16cd48031/nemesis-pkg/korea.projection/svc/hotspot.sh#L727-L744)

실차에서 필요한 증거는 펌웨어 및 모델 식별자, USB 설치·Launch·제거 결과, 현재 AP·DHCP 소유자, 동시 연결 시 iPhone과 comma four가 받은 DHCP 옵션, 순정 방화벽과 정책 라우팅의 관측 결과, 그리고 일반 인터넷 공유가 승인된 업스트림의 근거다. AP와 LTE를 각각 재연결하고 QuickBoot 전후에 같은 정보를 대조한다.

## KPWCPAA 2.4.9 대응 포크

Korea Projection 문서가 가리키는 공개 포크 `StopDragon/HMG-API`의 `korea-build` 브랜치에서 2.4.9 대응 커밋 `6258357444cdd07539fc2bcc416b76eb8e07fc5a`를 확인했다. 별도의 2.4.9 태그는 발견하지 못했다. 릴리스에 중첩된 무선 모드 ZIP의 `mod.json`과 `settings.json`은 이 커밋의 파일과 바이트 단위로 일치한다. 함께 배포된 `hooks.jar`의 SHA-256은 `4297fea31930e31cffce4a2dafbe5a1374c9c90f775758c47bc698c030fea7f1`이다. 해당 JAR의 재현 빌드와 실차 설치본 대조는 미검증이다. [포크 커밋](https://github.com/StopDragon/HMG-API/commit/6258357444cdd07539fc2bcc416b76eb8e07fc5a) · [모드 메타데이터](https://github.com/StopDragon/HMG-API/blob/6258357444cdd07539fc2bcc416b76eb8e07fc5a/mods/wireless-carplay-aa/mod.json#L1-L10)

릴리스는 일부 순정 방화벽 환경에서 Android Auto 연결에 필요한 경로를 열도록 모드를 변경했다고 설명한다. 해당 차종에서 수정 동작을 확인하지 못했다는 점도 표시한다. 이를 일반 IP 포워딩 및 CarPlay 동시 인터넷 공유의 근거로 사용하지 않는다. [Korea Projection 1.8.0 릴리스](https://github.com/StopDragon/korea-projection/releases/tag/v1.8.0)
