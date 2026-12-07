# NotiPlace

macOS 알림 배너 위치를 바꾸는 메뉴 막대 앱. 기본값은 가운데 아래(독 바로 위).

[PingPlace](https://github.com/NotWadeGrimridge/PingPlace) (GPL-3.0)의 위치 이동 로직만 남기고 다시 만들었다. 후원·외부 링크 없음, 네트워크 사용 없음.

## 기능

- 메뉴 막대 🔔 아이콘에서 9개 위치 선택
- 아래 줄 위치는 독이 있는 모니터의 독 바로 위에 붙는다 (듀얼 모니터 대응)
- "맥북 노치 바로 아래": 노치가 있는 화면의 메뉴 막대 바로 아래 가운데 (노치 화면이 없으면 알림이 뜨는 화면 기준)
- 로그인 시 자동 실행
- 권한이 없으면 아이콘이 🔕로 바뀌고 메뉴 맨 위에서 설정을 열 수 있다

## 설치

macOS 26 이상, Xcode Command Line Tools 필요.

```bash
make install
```

`~/Applications/NotiPlace.app`에 설치된다. 처음 실행하면 손쉬운 사용 권한을 켜야 한다(시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용).

### 서명

키체인에 `NotiPlace Local Signing` 코드 서명 인증서가 있으면 그것으로 서명하고, 없으면 애드혹 서명한다. 애드혹 서명은 다시 빌드할 때마다 권한이 풀린다. 그때는 아래 명령 후 다시 허용한다.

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
