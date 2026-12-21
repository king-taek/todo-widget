# To-do 위젯

화면 구석에 늘 떠 있는 작은 할 일 목록이다. Windows 10/11 용.

- 항상 위, 투명도 조절, 크기 조절, 트레이로 숨기기
- 직접 만든 분류로 묶기, 끌어서 순서 바꾸기와 분류 옮기기
- 할 일을 누르면 상세: 메모, 마감일(D-day), 이메일 제목, 하위 체크리스트
- 글자를 칠 때마다 저장. 앱이나 PC 를 꺼도 남는다
- exe 를 설치하지 않는다. bat 으로 실행하고, 새 버전은 GitHub 에서 알아서 받는다

> **검증 상태 (v1.2.0)**: 화면(`app/web`)은 브라우저에서 기능별로 확인했다. Windows 창을 띄우는 부분(`launch.ps1`, `app/host.ps1`)은 Windows 에서 아직 한 번도 실행해 보지 못했다. 처음 실행할 때 아래 "문제가 생기면"을 참고한다.

## 설치

1. 이 저장소의 **Code → Download ZIP** 으로 받아 원하는 폴더에 푼다. (예: `D:\Tools\todo-widget`)
2. `run_todo.bat` 을 더블클릭한다.
3. 화면 오른쪽 아래에 위젯이 뜨고, 작업 표시줄 트레이에 파란 체크 아이콘이 생긴다.

PC 를 켤 때 같이 뜨게 하려면 `run_todo.bat` 의 바로 가기를 `shell:startup` 폴더에 넣는다.

### 필요한 것

- Windows 10 또는 11
- Windows PowerShell 5.1 (Windows 에 들어 있음)
- Microsoft Edge WebView2 런타임 (Windows 11 과 최신 Windows 10 에는 들어 있음)

## 쓰는 법

| 하고 싶은 것 | 방법 |
|---|---|
| 할 일 추가 | 분류 오른쪽 `+` → 맨 아래 빈칸에 쓰고 Enter. Esc 로 닫기 |
| 분류 추가 | 맨 위 왼쪽 `+` |
| 이름 고치기 | 분류 이름을 눌러서 바로 고침. 접혀 있었으면 펼쳐짐 |
| 분류 순서 바꾸기 | 분류 줄을 누른 채 끌어서 놓음 |
| 완료 | 체크. 0.6초 안에 다시 누르면 취소. 완료된 것은 맨 아래 `완료` 분류로 감 |
| 상세 | 할 일을 누름. 마감일은 월일 4자리(예: `0105`) |
| 순서·분류 바꾸기 | 할 일을 끌어서 놓음 |
| 삭제 | 할 일이나 분류를 우클릭 |
| 창 옮기기 | 맨 위 줄의 빈 곳을 끌기 |
| 크기 바꾸기 | 오른쪽 아래 손잡이를 끌기 |
| 투명도 | 맨 위 슬라이더 |
| 글자 크기 | 맨 위 설정 버튼 → `-` `+` (90%~150%) |
| 버전, 업데이트 상태 보기 | 맨 위 설정 버튼 (글자 크기 아래 작은 글씨) |
| 항상 위 | 맨 위 핀 |
| 숨기기 | 맨 위 `-`. 트레이 아이콘을 누르면 다시 열림 |
| 테마, 업데이트 확인, 종료 | 트레이 아이콘 우클릭 |

## 내용이 저장되는 곳

`%APPDATA%\TodoWidget\`

| 파일 | 내용 |
|---|---|
| `todo.json` | 분류, 할 일, 투명도, 항상 위, 테마 |
| `todo.json.bak` | 바로 전에 저장한 내용 |
| `window.json` | 창 위치와 크기 |
| `host.log`, `launch.log` | 실행 기록, 오류 |

앱 폴더를 지우거나 새로 받아도 이 폴더는 그대로 남는다. 다른 PC 로 옮기려면 `todo.json` 을 복사한다.

## 자동 업데이트

- **켤 때마다** 창을 띄우기 전에 이 저장소 `main` 브랜치의 최신 커밋을 확인한다.
- 새 버전이 있으면 그 자리에서 받아 바로 적용하고 새 버전으로 뜬다. 다시 실행할 필요가 없다.
- 빨리 켜지는 것이 먼저다. 확인 요청은 맨 먼저 보내 두고 그 사이에 다른 준비를 하므로, 평소에는 켜지는 시간이 거의 늘지 않는다. 답은 시작 후 2초, 받기는 8초까지만 기다린다. 그 안에 안 끝나면 지금 버전으로 먼저 켜고 뒤에서 받아 둔다. 이 경우는 다음에 켤 때 적용된다.
- 켜 둔 채로 오래 쓰는 경우를 위해 6시간마다 한 번 더 확인한다. 쓰는 중에는 아무것도 바꾸지 않고 `app.new` 폴더에 준비만 해 두며, 트레이 메뉴의 **업데이트 적용 (다시 시작)** 으로 바로 적용할 수 있다.
- 교체할 때 이전 것은 `app.old` 로 남는다. 새 버전이 뜨지 못하면 `app.old` 로 되돌려 실행하고, 그 버전은 다시 받지 않는다 (`skip.sha`).
- 업데이트되는 것은 `app\` 폴더뿐이다. `run_todo.bat` 과 `launch.ps1` 은 바뀌지 않는다.
- 저장소가 공개여야 한다. 비공개 저장소는 로그인 없이 받을 수 없어 업데이트가 되지 않는다.
- 걸린 시간은 `host.log` 에 남는다. `startup check: up to date, ... ms` 는 확인까지, `window shown ... ms after start` 는 창이 뜰 때까지 걸린 시간이다.
- 지금 버전과 확인 결과는 설정 버튼을 누르면 글자 크기 아래에 보인다 (`최신`, `방금 업데이트됨`, `업데이트 확인 못함`).

`main` 에 올리는 커밋 하나하나가 곧 배포다. 확인이 끝난 것만 `main` 에 올린다.

## 폴더 구조

```
run_todo.bat        실행. launch.ps1 을 부르는 한 줄
launch.ps1          새 버전 교체 → 실행 → 실패하면 이전 버전으로 복구
app\                자동 업데이트되는 부분
  host.ps1          창, 트레이, 저장, 업데이트 (PowerShell + WinForms + WebView2)
  version.json      버전 표시
  web\              화면 (HTML, CSS, JS)
    index.html
    app.css         디자인 토큰과 스타일
    app.js          화면 동작
    vendor\htm-preact.js
  lib\              WebView2 SDK 의 DLL (Microsoft 서명)
DESIGN.md           디자인 규칙
CLAUDE.md           코드를 고칠 때의 규칙
```

화면만 고쳐 볼 때는 `app\web\index.html` 을 브라우저로 열면 된다. 이때는 파일 대신 브라우저 저장소에 저장한다.

## 문제가 생기면

| 증상 | 확인할 것 |
|---|---|
| bat 을 눌러도 아무것도 안 뜸 | `%APPDATA%\TodoWidget\launch.log`. 회사 정책이 PowerShell 스크립트 실행을 막고 있으면 이 방식으로는 실행할 수 없다 |
| "WebView2 를 시작하지 못했습니다" | WebView2 런타임이 없는 PC 다. Microsoft 의 "Evergreen WebView2 Runtime" 을 설치한다 |
| DLL 을 불러오지 못한다는 오류 | zip 을 풀 때 붙는 "인터넷에서 받은 파일" 표시 때문일 수 있다. `launch.ps1` 이 자동으로 지우지만, 안 되면 zip 파일의 속성에서 "차단 해제"를 한 뒤 다시 푼다 |
| 글자가 흐릿함 | 선명하게 그리는 설정이 막힌 경우다. `host.log` 에 `native helpers unavailable` 이 있는지 본다 |
| 투명도를 낮추면 화면이 비어 보임 | 알려 주면 다른 방식으로 바꾼다. 우선 투명도를 100% 로 둔다 |
| 화면을 직접 조사하고 싶음 | 환경 변수 `TODO_WIDGET_DEBUG=1` 로 실행하면 개발자 도구가 켜진다. F12 는 꺼져 있으므로 입력칸을 우클릭 → 검사로 연다 |

## 들어 있는 외부 파일

| 파일 | 출처 | 라이선스 |
|---|---|---|
| `app/lib/Microsoft.Web.WebView2.*.dll`, `WebView2Loader.dll` | Microsoft WebView2 SDK. PyPI 의 `pywebview 6.2.1` 배포본에 들어 있는 것을 그대로 가져옴 | Microsoft WebView2 SDK 라이선스 (BSD 형식) |
| `app/web/vendor/htm-preact.js` | npm `htm 3.1.1` 의 `preact/standalone.umd.js` (Preact 포함) | Apache-2.0 (htm), MIT (Preact) |

DLL 은 파일 속성 → 디지털 서명에서 서명자가 Microsoft Corporation 인지 확인할 수 있다. 직접 받은 것으로 바꾸려면 NuGet 의 `Microsoft.Web.WebView2` 패키지에서 `lib/net462` 의 두 DLL 과 `runtimes/win-*/native/WebView2Loader.dll` 을 같은 자리에 넣는다.
