# NotiPlace — Claude 설치 절차

사용자가 "설치해줘"라고 하면 아래 순서를 따른다. 사용자가 해야 할 일은 쉬운 말로 짧게 안내한다.

## 1. 환경 확인

```bash
sw_vers -productVersion   # 26.0 이상이어야 한다
which swiftc              # 없으면 사용자에게 xcode-select --install 실행을 안내하고 멈춘다
```

## 2. 서명용 인증서 (사용자 허락 필요)

먼저 사용자에게 묻는다: "다시 빌드해도 손쉬운 사용 권한이 풀리지 않도록, 이 맥의 키체인에 NotiPlace 전용 자체 서명 인증서를 하나 만들까요?"

- 허락하면: `./scripts/make-signing-cert.sh`
- 거절하면: 건너뛴다. Makefile이 애드혹 서명으로 자동 전환한다.

허락 없이 키체인에 항목을 만들지 않는다.

## 3. 빌드·설치·실행

```bash
pkill -x NotiPlace || true
make install
open ~/Applications/NotiPlace.app
```

## 4. 손쉬운 사용 권한 (사용자가 직접)

Claude는 이 권한을 대신 켤 수 없다. 권한 창의 허용 버튼을 대신 누르지 않는다. 사용자에게 안내한다:

- 뜬 창에서 허용하거나, 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 NotiPlace를 켠다.
- 설정 화면 열기: `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"`
- 메뉴 막대 아이콘이 🔔이면 성공, 🔕이면 아직 권한이 없다.

목록에 켜져 있는데도 🔕이면 예전 빌드의 허용 기록이 남은 것이다. 사용자 동의를 받고 아래를 실행한 뒤 앱을 다시 켜고 다시 허용받는다.

```bash
tccutil reset Accessibility local.kains4.NotiPlace
```

## 5. 테스트

```bash
osascript -e 'display notification "위치 테스트" with title "NotiPlace"'
```

Claude는 화면을 볼 수 없을 수 있으니, 알림이 어디에 떴는지 사용자에게 묻는다. 위치는 메뉴 막대 🔔 메뉴에서 바꾼다.

## 문제 해결

- 좌표를 봐야 하면 디버그 로그를 켠다: `defaults write local.kains4.NotiPlace debug -bool true` → `~/Library/Logs/NotiPlace.log`. 끝나면 `defaults delete local.kains4.NotiPlace debug`.
- 알림 배너는 오른쪽 화면 밖에서 미끄러져 들어온다. 처음 잡힌 배너 x 좌표는 애니메이션 도중 값이라 쓰면 안 된다. 가로 위치는 정지 위치(창 폭 − 배너 폭 − 16) 기준으로 계산한다.
- 듀얼 모니터: 알림은 주 모니터에 뜬다. 아래 줄 위치는 독이 있는 화면, "맥북 노치 바로 아래"는 노치가 있는 화면으로 옮긴다.
