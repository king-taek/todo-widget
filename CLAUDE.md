# 이 저장소에서 작업할 때

To-do 위젯. Windows 에서 `run_todo.bat` 으로 실행하는 작은 할 일 목록이다. 구조와 사용법은 `README.md` 에 있다.

## 꼭 지킬 것

- **화면을 고칠 때는 `DESIGN.md` 를 먼저 읽고 따른다.** 색, 크기, 간격, 시간은 `app/web/app.css` 의 토큰만 쓴다. 토큰 값을 바꾸면 `DESIGN.md` 의 표도 같이 고친다.
- **`main` 에 올리는 커밋은 곧 모든 사용자에게 배포된다.** 자동 업데이트가 `main` 의 최신 커밋을 받아 가기 때문이다. 확인이 안 된 변경은 다른 브랜치에 둔다.
- **자동 업데이트는 `app\` 폴더만 바꾼다.** `run_todo.bat` 과 `launch.ps1` 을 고쳐도 이미 설치한 사람에게는 가지 않는다. 그래서 이 둘은 되도록 고치지 않고, 고쳐야 하면 README 에 "다시 받아야 함"을 적는다.
- **`app.new` 는 완성된 폴더일 때만 그 이름을 갖는다.** 만드는 중에는 `app.new.part` 다. `launch.ps1` 은 `app.new` 가 있으면 무조건 교체하므로 이 약속을 깨면 반쯤 받은 버전이 실행된다.
- **켤 때는 아무것도 기다리지 않는다.** 빈 창을 먼저 띄우고, 업데이트 확인은 그 뒤에 한다. 인터넷 요청은 `host.ps1` 의 `$UpdateWorker` 안에서만 한다. 이 블록은 별도 runspace(다른 스레드)에서 돌아 바깥의 함수와 변수를 쓸 수 없다. .NET 의 비동기 요청도 주소와 프록시를 찾는 동안에는 부른 쪽을 멈추므로 창을 그리는 스레드에서 부르지 않는다.
- **새 버전은 다음 실행 때 적용한다.** 실행 중에는 WebView2 DLL 이 잡혀 있어 `app\` 폴더 이름을 바꿀 수 없다. 그래서 `Restart-ViaLauncher` 는 지금 프로세스가 끝나기를 기다렸다가 `launch.ps1` 을 부른다.
- **`host.ps1` 맨 위의 `trap` 을 지우지 않는다.** 켜는 도중에 실패하면 뮤텍스를 지우고 오류를 `launch.ps1` 로 넘긴다. 없으면 되돌린 이전 버전이 이미 떠 있는 줄 알고 조용히 끝난다. WebView2 DLL 을 불러온 뒤에 실패하면 폴더가 잡혀 있어 되돌리기 자체가 안 될 수 있다(아직 남은 한계).
- **업데이트 검증 목록을 맞춘다.** `host.ps1` 의 `Install-Staged`(`$UpdateWorker` 안)는 받은 폴더에 꼭 있어야 할 파일을 확인한다. `app\` 안의 파일 이름이나 위치를 바꾸면 그 목록도 고친다.
- **`.ps1` 은 UTF-8(BOM 있음), 줄바꿈 CRLF 로 저장한다.** Windows PowerShell 5.1 은 BOM 이 없으면 한글을 깨뜨린다. `.bat` 은 영문만 쓰고 CRLF 로 저장한다. `.gitattributes` 가 이 파일들의 줄바꿈 변환을 막고 있다.
- **PowerShell 5.1 문법만 쓴다.** `?.`, `??`, 삼항 연산자, `&&` 는 7 버전 문법이라 쓰지 않는다.
- **사용자 데이터 형식(`todo.json`)을 바꿀 때는 예전 파일도 읽히게 한다.** `app.js` 의 `normalize` 가 빠진 값을 채운다. 필드를 없애거나 뜻을 바꾸지 않는다.

## 구조 한눈에

- `app/web/app.js`: 화면 전체. Preact 컴포넌트 하나(`App`). 호스트와는 `window.chrome.webview` 메시지로만 주고받는다.
  - 화면 → 호스트: `ready`, `save`, `opacity`, `pin`, `hide`, `dragStart`/`dragEnd`, `resizeStart`/`resizeEnd`, `done`/`undone`(완료 기록 한 줄 추가/삭제), `openDone`
  - 호스트 → 화면: `init`(저장된 내용, 버전, 업데이트 상태), `theme`, `check`(업데이트 상태가 바뀜)
  - 호스트는 주소 끝에 `#dark` / `#light` 를 붙여 연다. 내용을 받기 전부터 바탕색을 맞추기 위해서다 (`index.html`).
- 완료 분류의 줄은 펼쳤을 때만 만든다 (`state.doneRows`). 접힌 동안에는 DOM 에 없다.
- `app/host.ps1`: 창과 트레이, 파일 저장, 업데이트. 화면 내용은 모른다. 받은 JSON 을 그대로 파일에 쓴다.
- 완료·해제·삭제 애니메이션은 `state.leaving[id]` 의 단계 번호로 움직인다 (`app.js` 생성자 주석 참고).
- 끌어 옮기기는 브라우저의 드래그 앤 드롭을 쓰지 않는다. `sortArm` → `sortStart` → `sortUpdate` → `sortEnd` 가 포인터 이벤트로 직접 한다. 끄는 동안의 상태는 `state` 가 아니라 `this.sort` 에 있고, 줄에는 `data-id`, 분류에는 `data-g` 가 있어야 한다.

## 확인하는 법

- 화면: `app/web/index.html` 을 브라우저로 연다. 저장은 브라우저 저장소로 대신한다. 창 이동, 투명도, 숨기기는 브라우저에서 동작하지 않는다.
- 호스트: Windows 에서 `run_todo.bat` 을 실행한다. 오류는 `%APPDATA%\TodoWidget\` 의 `launch.log`, `host.log` 에 남는다.
- 업데이트: 폴더에 `app.new` 를 직접 만들어 놓고 실행해 교체되는지, 일부러 깨진 `host.ps1` 을 넣어 `app.old` 로 되돌아가는지 본다.
