# Kubell

Kubernetes 클러스터의 Prometheus를 직접 폴링해서 macOS 알림을 보내주는 메뉴바 앱.
Alertmanager 없이 클러스터별 프로필과 alert rule을 앱에서 직접 정의한다.

- 멀티 클러스터 (프로필별 kubectl proxy 자동 관리)
- rule 발화 → macOS 알림, 메뉴바 뱃지, 대시보드 표시
- 읽음 / 무시(1시간·24시간·해소될 때까지·영구) 트리아지
- Prometheus 없는 클러스터에는 내장 메트릭 스택 설치 가능
  (Prometheus + kube-state-metrics + node-exporter, `alerts-dashboard-metrics` 네임스페이스)

## 요구 사항

| 항목 | 버전 / 설치 |
|---|---|
| macOS | 26.0 이상 |
| Xcode | 26 (Swift 6) |
| xcodegen | `brew install xcodegen` |
| kubectl | 클러스터 접근용. `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin` 순으로 자동 탐색 |

## 빌드

`.xcodeproj`는 저장소에 없고 `project.yml`에서 생성한다.

```sh
# 1. Xcode 프로젝트 생성
xcodegen generate

# 2. 빌드
xcodebuild -project Kubell.xcodeproj -scheme Kubell \
  -configuration Debug -derivedDataPath build build

# 3. 실행
open build/Build/Products/Debug/Kubell.app
```

Xcode GUI로 하려면 `xcodegen generate` 후 `Kubell.xcodeproj` 열고 Run.

소스 파일을 **추가/삭제/이동**했을 때만 `xcodegen generate`를 다시 실행하면 된다.
기존 파일 수정은 바로 빌드해도 됨.

## 테스트

코어 로직(AlertsCore SPM 패키지)에 Swift Testing 테스트가 있다.

```sh
cd AlertsCore && swift test
```

## 재실행 (개발 루프)

앱이 kubectl proxy 자식 프로세스를 띄우므로 재빌드 후에는 둘 다 정리하고 실행:

```sh
pkill -x Kubell; pkill -f "kubectl proxy -p 0"; sleep 1
open build/Build/Products/Debug/Kubell.app
```

## 데이터 위치

| 파일 | 내용 |
|---|---|
| `~/Library/Application Support/Kubell/profiles.json` | 클러스터 프로필 + rule |
| `~/Library/Application Support/Kubell/triage.json` | 읽음 / 무시 상태 |

앱이 실행 중일 때 이 파일들을 직접 수정하면 앱이 덮어쓴다. 수정 전에 앱을 종료할 것.

## 참고

- 메뉴바 전용 앱(`LSUIElement`)이라 Dock에는 안 뜬다. 대시보드는 메뉴바 팝오버에서 연다.
- 로그인 시 자동 실행은 설정(⌘,)에서 켠다. 앱 경로를 옮겼으면 토글을 껐다 켜서 재등록.
- 감시는 Mac이 깨어 있는 동안만 동작한다. 잠들면 폴링도 멈춤.
