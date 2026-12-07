# NotiPlace

macOS 알림 배너 위치를 바꾸는 메뉴 막대 앱. 기본값은 가운데 아래(독 바로 위).

[PingPlace](https://github.com/NotWadeGrimridge/PingPlace) (GPL-3.0)의 위치 이동 로직만 남기고 다시 만들었다. 후원·외부 링크 없음, 네트워크 사용 없음.

## 기능

<img src="docs/picker.png" width="300" alt="메뉴의 위치 선택 그림: 위 외장 모니터, 아래 맥북 화면(노치·독 포함), 파란 네모가 선택된 위치">

- 메뉴 막대 🔔 아이콘을 누르면 실제 모니터 배치를 그린 그림이 나오고, 그 위의 네모를 눌러 위치를 고른다. 마우스를 올리면 실제 화면에 미리보기 배너가 뜬다
- 아래 줄 위치는 독이 있는 모니터의 독 바로 위에 붙는다 (듀얼 모니터 대응)
- "맥북 노치 바로 아래": 노치가 있는 화면의 메뉴 막대 바로 아래 가운데 (노치 화면이 없으면 알림이 뜨는 화면 기준)
- 로그인 시 자동 실행
- 권한이 없으면 아이콘이 🔕로 바뀌고 메뉴 맨 위에서 설정을 열 수 있다

## Claude로 설치하기

[Claude Code](https://claude.com/claude-code)(터미널·데스크톱 앱 어디서든)에 아래 문장을 그대로 붙여 넣으면 된다.

```text
https://github.com/kains4/NotiPlace 를 ~/github/NotiPlace 에 클론하고, 저장소의 CLAUDE.md 절차대로 설치해줘.
```

Claude가 하는 일과 내가 할 일:

| 단계 | 누가 | 내용 |
|---|---|---|
| 1. 클론·환경 확인 | Claude | macOS 26 이상, `swiftc` 있는지 확인 |
| 2. 서명용 인증서 | Claude (내 허락 후) | 키체인에 이 맥 전용 자체 서명 인증서를 만든다. 다시 빌드해도 권한이 안 풀리게 하는 용도. 거절하면 애드혹 서명으로 진행 |
| 3. 빌드·설치·실행 | Claude | `make install` → `~/Applications/NotiPlace.app` 실행 |
| 4. 손쉬운 사용 허용 | **나** | 권한 창에서 허용. Claude는 대신 켤 수 없다 |
| 5. 테스트 알림 | Claude | 알림을 띄우고 어디에 떴는지 물어본다 |

메뉴 막대 아이콘이 🔔이면 작동 중, 🔕이면 권한이 없는 상태다.

## 직접 설치

macOS 26 이상, Xcode Command Line Tools 필요.

```bash
make install
```

`~/Applications/NotiPlace.app`에 설치된다. 처음 실행하면 손쉬운 사용 권한을 켜야 한다(시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용).

### 서명

키체인에 `NotiPlace Local Signing` 코드 서명 인증서가 있으면 그것으로 서명하고, 없으면 애드혹 서명한다. 인증서는 아래 스크립트로 만든다(이 맥의 로그인 키체인에만 추가, 10년 유효).

```bash
./scripts/make-signing-cert.sh
```

애드혹 서명은 다시 빌드할 때마다 권한이 풀린다. 그때는 아래 명령 후 다시 허용한다.

```bash
tccutil reset Accessibility local.kains4.NotiPlace
```

다른 인증서를 쓰려면 `make install SIGN_ID="인증서 이름"`.

### 디버그 로그

```bash
defaults write local.kains4.NotiPlace debug -bool true
```

`~/Library/Logs/NotiPlace.log`에 창·배너 좌표를 남긴다. 끄려면 `defaults delete local.kains4.NotiPlace debug`.

## 라이선스

GPL-3.0 (원본을 따름)
