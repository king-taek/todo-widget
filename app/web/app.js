/* To-do 위젯 화면. 창 제어와 파일 저장은 host.ps1 이 맡고, 여기서는 메시지만 주고받는다. */
(function () {
  'use strict';
  var html = htmPreact.html, render = htmPreact.render, Component = htmPreact.Component;

  /* ---------- 호스트 연결 (WebView2). 브라우저로 직접 열면 localStorage 로 대신한다 ---------- */
  var wv = window.chrome && window.chrome.webview;
  var Host = {
    real: !!wv,
    post: function (m) { if (wv) wv.postMessage(m); },
    on: function (fn) { if (wv) wv.addEventListener('message', function (e) { fn(e.data); }); },
    save: function (json) {
      if (wv) wv.postMessage({ type: 'save', json: json });
      else { try { localStorage.setItem('todo-widget', json); } catch (x) {} }
    }
  };

  var HOLD = 600, SLOW = 300, BASE = 200, FAST = 120, QUICK = 80;
  var DONE = '__done';
  function ms(n) { return matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : n; }
  function pad(x) { return (x < 10 ? '0' : '') + x; }
  function dayKey() { var d = new Date(); return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()); }
  function midnight() { var d = new Date(); d.setHours(0, 0, 0, 0); return d; }
  function dday(iso) {
    var a = iso.split('-').map(Number);
    var n = Math.round((new Date(a[0], a[1] - 1, a[2]) - midnight()) / 86400000);
    return { n: n, label: n === 0 ? 'D-day' : n > 0 ? 'D-' + n : 'D+' + -n };
  }
  /* 월일 4자리 -> 오늘 이후로 가장 가까운 해의 날짜. 없는 날짜면 '' */
  function nearest(v) {
    var mm = Number(v.slice(0, 2)), dd = Number(v.slice(2)), t = midnight();
    for (var y = t.getFullYear(); y < t.getFullYear() + 9; y++) {
      var dt = new Date(y, mm - 1, dd);
      if (dt.getMonth() === mm - 1 && dt.getDate() === dd && dt >= t) return y + '-' + pad(mm) + '-' + pad(dd);
    }
    return '';
  }
  /* 글자 크기: 90% ~ 150%, 10% 단위 */
  var FZ_MIN = 90, FZ_MAX = 150, FZ_STEP = 10;
  function clampFz(v) { v = Math.round((Number(v) || 100) / FZ_STEP) * FZ_STEP; return Math.min(FZ_MAX, Math.max(FZ_MIN, v)); }
  /* 완료한 시각. 날짜별 기록에 쓴다 */
  function stamp() { var d = new Date(); return dayKey() + 'T' + pad(d.getHours()) + ':' + pad(d.getMinutes()); }
  var DOW = ['일', '월', '화', '수', '목', '금', '토'];
  /* 완료 기록 파일에 적을 한 줄의 재료. 해제할 때 같은 줄을 찾아 지우려고 할 일에도 남겨 둔다 */
  /* 완료 기록에 제목 아래로 딸려 가는 내용. 한 줄이 한 항목이고, 호스트가 두 칸 들여 적는다 */
  function doneDetail(it) {
    function one(v) { return String(v == null ? '' : v).replace(/\s+/g, ' ').trim(); }
    var out = [];
    if (it.due) out.push('- 마감: ' + one(it.due));
    if (one(it.mail)) out.push('- 메일 제목: ' + one(it.mail));
    String(it.note || '').split(/\r?\n/).map(function (l) { return l.replace(/\s+$/, ''); }).filter(function (l) { return l.trim(); })
      .forEach(function (l, n) { out.push(n ? '  ' + l : '- 메모: ' + l.replace(/^\s+/, '')); });
    (it.subs || []).forEach(function (x) { if (one(x.text)) out.push('- [' + (x.done ? 'x' : ' ') + '] ' + one(x.text)); });
    return out;
  }
  function doneRecord(at, text, group) {
    var a = at.slice(0, 10).split('-').map(Number);
    return { date: at.slice(0, 10), time: at.slice(11, 16), dow: DOW[new Date(a[0], a[1] - 1, a[2]).getDay()], text: text, group: group || '' };
  }
  /* 업데이트 상태(호스트의 CheckResult) -> 설정 창의 작은 글씨 */
  var CHECK = { checking: '확인 중', latest: '최신', updated: '방금 업데이트됨', staged: '다음에 켤 때 업데이트', skipped: '새 버전 건너뜀', none: '업데이트 확인 못함' };
  function isEnter(e) { return e.key === 'Enter' && !e.isComposing && e.keyCode !== 229; }

  var DEFAULTS = {
    v: 1, n: 10,
    groups: [{ id: 'g1', name: '진행 중' }, { id: 'g2', name: '메일 회신 필요' }, { id: 'g3', name: '대기' }],
    items: [], closed: {}, op: 100, pinned: true, theme: 'light', accent: '#2563EB', fz: 100
  };
  function normalize(d) {
    var o = Object.assign({}, DEFAULTS, d && typeof d === 'object' ? d : {});
    if (!Array.isArray(o.groups)) o.groups = DEFAULTS.groups;
    if (!Array.isArray(o.items)) o.items = [];
    if (!o.closed || typeof o.closed !== 'object') o.closed = {};
    if (!(DONE in o.closed)) o.closed = Object.assign({}, o.closed, { __done: true });
    o.items = o.items.map(function (i) {
      return { id: String(i.id), g: i.g, text: String(i.text || ''), done: !!i.done, note: i.note || '', due: i.due || '', mail: i.mail || '', subs: Array.isArray(i.subs) ? i.subs : [], noteH: Number(i.noteH) || 0, doneAt: i.doneAt || '', doneRec: i.doneRec && typeof i.doneRec === 'object' ? i.doneRec : null };
    });
    o.op = Math.min(100, Math.max(30, Number(o.op) || 100));
    o.theme = o.theme === 'dark' ? 'dark' : 'light';
    o.fz = clampFz(o.fz);
    /* 새 id 가 기존 것과 겹치지 않게 */
    var max = Number(o.n) || 0;
    o.groups.concat(o.items).forEach(function (x) { var m = /(\d+)$/.exec(x.id); if (m) max = Math.max(max, Number(m[1])); });
    o.items.forEach(function (i) { i.subs.forEach(function (s) { var m = /(\d+)$/.exec(s.id); if (m) max = Math.max(max, Number(m[1])); }); });
    o.n = max;
    return o;
  }

  var Icon = {
    plus: function (s) { return html`<svg aria-hidden="true" width=${s} height=${s} viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 5v14M5 12h14" /></svg>`; },
    pin: html`<svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 4h6l-1 6 3 3H7l3-3z" /><path d="M12 13v7" /></svg>`,
    sliders: html`<svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M4 7h10M18 7h2M4 17h4M12 17h8" /><circle cx="16" cy="7" r="2" /><circle cx="10" cy="17" r="2" /></svg>`,
    minus: html`<svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M6 12h12" /></svg>`,
    back: html`<svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M15 6l-6 6 6 6" /></svg>`,
    pencil: html`<svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 20h4L19 9l-4-4L4 16v4z" /><path d="M13.5 6.5l4 4" /></svg>`,
    trash: html`<svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h16M10 11v6M14 11v6M6 7l1 12h10l1-12M9 7V4h6v3" /></svg>`,
    folder: html`<svg aria-hidden="true" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z" /></svg>`,
    grip: html`<svg aria-hidden="true" width="12" height="12" viewBox="0 0 10 10" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linecap="round"><path d="M9 3L3 9M9 6.5L6.5 9" /></svg>`,
    chev: function (closed) { return html`<svg class=${'chev' + (closed ? ' is-closed' : '')} aria-hidden="true" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M6 9l6 6 6-6" /></svg>`; }
  };

  class App extends Component {
    constructor(props) {
      super(props);
      var d = normalize(props.data);
      this.n = d.n;
      this.tm = {};
      this.prev = {};
      this.state = {
        groups: d.groups, items: d.items, closed: d.closed, op: d.op, pinned: d.pinned !== false, theme: d.theme, accent: d.accent, fz: d.fz, settings: false,
        openId: null, target: null, draft: '', subDraft: '', dueText: '', subAdding: false, menu: null, edit: null,
        /* 진행 중인 애니메이션 단계. 1 줄 긋고 대기, 2 접히는 중(완료), 3 줄 걷고 대기, 5 접히는 중(해제), 4 자리 벌어지며 등장, 6 완료 취소 */
        leaving: {}, gLeaving: {}, closing: false, returned: false, opening: false, day: dayKey(),
        /* 완료 분류의 줄은 펼쳤을 때만 만든다. 완료한 것은 계속 쌓여서, 접혀 있어도 다 만들면 켜질 때 느려진다 */
        doneRows: !d.closed[DONE],
        check: (props.info && props.info.check) || '', sha: (props.info && props.info.sha) || ''
      };
      this.lastRefs = this.refs();
    }

    componentDidMount() {
      var self = this;
      this.applyTheme();
      Host.on(function (m) {
        if (!m || !m.type) return;
        if (m.type === 'theme') self.setState({ theme: m.value === 'dark' ? 'dark' : 'light' });
        else if (m.type === 'check') self.setState({ check: m.value, sha: m.sha || '' });   /* 업데이트 확인은 화면이 뜬 뒤에 끝난다 */
      });
      /* 자정이 지나면 D-day 를 다시 계산한다 */
      this.tm.day = setInterval(function () { var k = dayKey(); if (k !== self.state.day) self.setState({ day: k }); }, 60000);
      this.onKey = function (e) {
        if (e.key !== 'Escape' || e.defaultPrevented) return;
        if (self.sort) { e.preventDefault(); self.sortEnd(true); return; }
        if (self.state.edit) return;
        if (self.state.menu || self.state.settings) self.setState({ menu: null, settings: false });
        else if (self.state.openId && !self.state.subAdding && !self.state.closing) self.closeDetail();
      };
      document.addEventListener('keydown', this.onKey);
      if (!Host.real) document.documentElement.style.opacity = this.state.op / 100;
    }
    componentWillUnmount() {
      var tm = this.tm;
      Object.keys(tm).forEach(function (k) { clearTimeout(tm[k]); clearInterval(tm[k]); });
      document.removeEventListener('keydown', this.onKey);
    }
    componentDidUpdate() {
      var st = this.state, ps = this.prev, self = this;
      this.prev = { target: st.target, menu: st.menu, subAdding: st.subAdding, theme: st.theme, accent: st.accent, fz: st.fz, edit: st.edit };
      function focus(sel) {
        clearTimeout(self.tm.focus);
        self.tm.focus = setTimeout(function () { var el = document.querySelector(sel); if (el) { el.focus(); if (sel === '[data-edit]' && el.select) el.select(); } self.reveal(sel); }, 30);
      }
      if (st.target && st.target !== ps.target) focus('[data-add-input="' + st.target + '"]');
      if (st.menu && !ps.menu) focus('[data-menu-item]');
      if (st.subAdding && !ps.subAdding) focus('[data-sub-input]');
      if (st.edit && st.edit !== ps.edit) focus('[data-edit]');
      if (st.theme !== ps.theme || st.accent !== ps.accent || st.fz !== ps.fz) this.applyTheme();
      this.persist();
    }

    /* ---------- 저장: 내용이 바뀐 렌더마다 파일에 쓴다 ---------- */
    refs() { var s = this.state; return [s.groups, s.items, s.closed, s.op, s.pinned, s.theme, s.accent, s.leaving, s.fz]; }
    persist() {
      var r = this.refs(), last = this.lastRefs;
      if (r.every(function (x, i) { return x === last[i]; })) return;
      this.lastRefs = r;
      var s = this.state;
      /* 완료/해제 애니메이션 도중에 꺼져도 결과가 남도록 진행 중인 것은 끝난 상태로 적는다 */
      var items = s.items.map(function (i) {
        var lv = s.leaving[i.id];
        return lv === 1 || lv === 2 ? Object.assign({}, i, { done: true }) : lv === 3 || lv === 5 ? Object.assign({}, i, { done: false }) : i;
      });
      Host.save(JSON.stringify({ v: 1, n: this.n, groups: s.groups, items: items, closed: s.closed, op: s.op, pinned: s.pinned, theme: s.theme, accent: s.accent, fz: s.fz }));
    }
    applyTheme() {
      var el = document.documentElement;
      el.dataset.theme = this.state.theme;
      el.style.setProperty('--ac', this.state.accent || '#2563EB');
      el.style.setProperty('--fz', String(this.state.fz / 100));
    }

    /* ---------- 보조 ---------- */
    reveal(sel) {
      var self = this;
      function go() {
        var el = document.querySelector(sel); if (!el) return;
        var sc = el.closest('.list, .detail'); if (!sc) return;
        var e = el.getBoundingClientRect(), r = sc.getBoundingClientRect();
        if (e.bottom > r.bottom - 16) sc.scrollTop += e.bottom - r.bottom + 16;
        else if (e.top < r.top + 8) sc.scrollTop -= r.top - e.top + 8;
      }
      go(); clearTimeout(this.tm.reveal); this.tm.reveal = setTimeout(go, ms(SLOW + 20));
    }
    phase(id, n) {
      var l = Object.assign({}, this.state.leaving);
      if (n) l[id] = n; else delete l[id];
      return l;
    }
    grow(id) {
      var self = this;
      clearTimeout(this.tm['in' + id]);
      this.tm['in' + id] = setTimeout(function () { self.setState({ leaving: self.phase(id, 0) }); }, ms(SLOW));
    }
    upd(id, patch) {
      this.setState({ items: this.state.items.map(function (i) { return i.id === id ? Object.assign({}, i, patch) : i; }) });
    }

    /* ---------- 그 자리에서 이름 고치기 (우클릭 메뉴의 수정) ---------- */
    finishEdit(text) {
      var ed = this.state.edit; if (!ed) return;
      var v = (text == null ? '' : String(text)).trim();
      this.setState({ edit: null });
      if (!v) return;                                   /* 비우고 끝내면 고치지 않은 것으로 본다 */
      if (ed.kind === 'item') this.upd(ed.id, { text: v });
      else {
        var cur = this.state.items.find(function (i) { return i.id === ed.parent; });
        if (cur) this.upd(cur.id, { subs: cur.subs.map(function (y) { return y.id === ed.id ? Object.assign({}, y, { text: v }) : y; }) });
      }
    }
    editInput(value) {
      var self = this;
      return html`<input class="add-input" aria-label="이름 고치기" data-edit defaultValue=${value}
        onKeyDown=${function (e) {
          if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); self.setState({ edit: null }); }
          else if (isEnter(e)) { e.preventDefault(); self.finishEdit(e.target.value); }
        }}
        onBlur=${function (e) { if (self.state.edit) self.finishEdit(e.target.value); }} />`;
    }

    /* ---------- 할 일 ---------- */
    addItem(gid, text, extra) {
      var self = this, id = 'i' + (++this.n);
      this.setState(Object.assign({
        leaving: this.phase(id, 4),
        items: this.state.items.concat([{ id: id, g: gid, text: text, done: false, note: '', due: '', mail: '', subs: [] }])
      }, extra));
      this.grow(id);
      setTimeout(function () { if (self.state.target) self.reveal('[data-add-input="' + self.state.target + '"]'); }, 30);
    }
    land(id, done) {
      var st = this.state;
      function home(x) { return done || st.groups.some(function (g) { return g.id === x.g; }) || !st.groups.length ? x.g : st.groups[0].id; }
      var cur = st.items.find(function (x) { return x.id === id; });
      var rec = null;
      if (cur && done) {
        /* 완료가 확정된 순간에 날짜별 기록 파일에 적는다: 제목 한 줄, 그 아래에 마감일·메일 제목·메모·하위 항목 */
        var grp = st.groups.find(function (g) { return g.id === cur.g; });
        rec = doneRecord(cur.doneAt || stamp(), cur.text, grp ? grp.name : '');
        Host.post(Object.assign({ type: 'done', detail: doneDetail(cur) }, rec));
      } else if (cur && cur.doneRec) {
        /* 완료를 해제하면 적어 둔 줄을 지운다 */
        Host.post(Object.assign({ type: 'undone' }, cur.doneRec));
      }
      this.setState({ leaving: this.phase(id, 4), items: st.items.map(function (x) {
        return x.id === id ? Object.assign({}, x, { done: done, g: home(x), doneAt: done ? (x.doneAt || stamp()) : '', doneRec: rec }) : x;
      }) });
      this.grow(id);
    }
    complete(id) {
      var self = this, at = stamp();
      this.setState({ leaving: this.phase(id, 1), items: this.state.items.map(function (x) { return x.id === id ? Object.assign({}, x, { doneAt: at }) : x; }) });
      this.tm[id] = setTimeout(function () {
        self.setState({ leaving: self.phase(id, 2) });
        self.tm[id] = setTimeout(function () { self.land(id, true); }, ms(SLOW));
      }, ms(HOLD));
    }
    restore(id) {
      var self = this;
      this.setState({ leaving: this.phase(id, 3) });
      this.tm[id] = setTimeout(function () {
        self.setState({ leaving: self.phase(id, 5) });
        self.tm[id] = setTimeout(function () { self.land(id, false); }, ms(SLOW));
      }, ms(HOLD));
    }
    uncomplete(id) {
      var self = this;
      clearTimeout(this.tm[id]);
      this.setState({ leaving: this.phase(id, 6), items: this.state.items.map(function (x) { return x.id === id ? Object.assign({}, x, { doneAt: '' }) : x; }) });
      this.tm[id] = setTimeout(function () { self.setState({ leaving: self.phase(id, 0) }); }, ms(SLOW));
    }
    vanishItem(id) {
      var self = this;
      clearTimeout(this.tm[id]);
      this.setState({ menu: null, leaving: this.phase(id, 2) });
      this.tm[id] = setTimeout(function () {
        self.setState({ leaving: self.phase(id, 0), items: self.state.items.filter(function (x) { return x.id !== id; }) });
      }, ms(SLOW));
    }
    move(id, gid, beforeId, quiet, cb) {
      var it = this.state.items.find(function (x) { return x.id === id; });
      if (!it || id === beforeId) { if (cb) cb(); return; }
      var rest = this.state.items.filter(function (x) { return x.id !== id; });
      var at = beforeId ? rest.findIndex(function (x) { return x.id === beforeId; }) : -1;
      var moved = Object.assign({}, it, { g: gid });
      if (at < 0) rest.push(moved); else rest.splice(at, 0, moved);
      if (quiet) { this.setState({ items: rest }, cb); return; }   /* 끌어 놓기: 이미 그 자리에 와 있으므로 등장 애니메이션이 없다 */
      this.setState({ items: rest, leaving: this.phase(id, 4) }, cb);
      this.grow(id);
    }

    /* ---------- 분류 ---------- */
    addGroup() {
      var id = 'g' + (++this.n);
      this.setState({ groups: this.state.groups.concat([{ id: id, name: '새 분류' }]), target: id, draft: '', leaving: this.phase(id, 4) });
      this.grow(id);
    }
    moveGroup(id, beforeId, quiet, cb) {
      var g = this.state.groups.find(function (x) { return x.id === id; });
      if (!g || id === beforeId) { if (cb) cb(); return; }
      var rest = this.state.groups.filter(function (x) { return x.id !== id; });
      var at = beforeId ? rest.findIndex(function (x) { return x.id === beforeId; }) : -1;
      if (at < 0) rest.push(g); else rest.splice(at, 0, g);
      if (quiet) { this.setState({ groups: rest }, cb); return; }
      this.setState({ groups: rest, leaving: this.phase(id, 4) }, cb);
      this.grow(id);
    }

    /* ---------- 끌어 옮기기 ----------
       누른 채 조금 움직이면(터치는 잠깐 누르고 있으면) 그 줄이 떠올라 포인터를 따라다니고,
       다른 줄들은 놓일 자리를 비켜 준다. 놓으면 그 자리로 내려앉은 뒤에 순서를 바꾼다.
       끄는 동안에는 화면을 다시 그리지 않고 translate 만 바꾼다. 상태는 this.sort 에 둔다. */
    sortArm(e, kind, id) {
      if (this.sort || this.arm || (e.pointerType === 'mouse' && e.button !== 0)) return;
      var self = this, touch = e.pointerType === 'touch';
      var a = this.arm = { kind: kind, id: id, x: e.clientX, y: e.clientY, pid: e.pointerId, src: e.currentTarget };
      a.move = function (ev) {
        if (ev.pointerId !== a.pid) return;
        if (self.sort) { self.sort.x = ev.clientX; self.sort.y = ev.clientY; self.sortUpdate(); return; }
        var far = Math.abs(ev.clientX - a.x) + Math.abs(ev.clientY - a.y);
        if (touch) { if (far > 8) self.sortDisarm(); }          /* 누르고 있기 전에 움직이면 스크롤이다 */
        else if (far > 4) self.sortStart(ev.clientX, ev.clientY);
      };
      a.up = function (ev) { if (ev.pointerId !== a.pid) return; if (self.sort) self.sortEnd(ev.type !== 'pointerup'); else self.sortDisarm(); };
      a.touch = function (ev) { if (self.sort) ev.preventDefault(); };
      a.blur = function () { if (self.sort) self.sortEnd(true); else self.sortDisarm(); };
      addEventListener('pointermove', a.move); addEventListener('pointerup', a.up); addEventListener('pointercancel', a.up);
      addEventListener('touchmove', a.touch, { passive: false }); addEventListener('blur', a.blur);
      if (touch) a.timer = setTimeout(function () { self.sortStart(a.x, a.y); }, 280);
    }
    sortDisarm() {
      var a = this.arm; if (!a) return;
      clearTimeout(a.timer);
      removeEventListener('pointermove', a.move); removeEventListener('pointerup', a.up); removeEventListener('pointercancel', a.up);
      removeEventListener('touchmove', a.touch); removeEventListener('blur', a.blur);
      this.arm = null;
    }
    sortStart(x, y) {
      var a = this.arm, list = document.querySelector('.list');
      var el = a && list && a.src.closest(a.kind === 'item' ? '.row' : '.grp');
      if (!el) { this.sortDisarm(); return; }
      if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
      var lr = list.getBoundingClientRect(), r = el.getBoundingClientRect(), base = list.scrollTop - lr.top;
      var d = { kind: a.kind, id: a.id, el: el, list: list, x: x, y: y, x0: a.x, y0: a.y, top0: r.top, grab: a.y - r.top, els: [], stops: [], p: -1 };
      var seen = false, wait = [];
      function add(node, o) {
        if (node === el) { seen = true; d.p0 = d.stops.length; return; }
        var b = node.getBoundingClientRect();
        o.el = node; o.top = b.top + base; o.h = b.height; o.after = seen; o.dy = 0;
        if (o.stop) { o.si = d.stops.length; d.stops.push(o); wait.forEach(function (w) { w.si = o.si; }); wait = []; }
        else wait.push(o);
        d.els.push(o);
      }
      var groups = [].slice.call(list.querySelectorAll('.grp'));
      if (a.kind === 'item') {
        d.h = r.height;
        groups.forEach(function (g) {
          var gid = g.getAttribute('data-g'), open = g.classList.contains('is-open'), fixed = g.classList.contains('is-fixed');
          if (fixed && d.max == null) d.max = d.stops.length;      /* 완료 분류 앞까지만 놓을 수 있다 */
          add(g.querySelector('.grp-head'), { stop: true, head: true, g: gid, open: open });
          if (!open) return;
          [].forEach.call(g.querySelectorAll('.row'), function (n) { add(n, { stop: true, g: gid, id: n.getAttribute('data-id') }); });
          var ad = g.querySelector('.add'); if (ad) add(ad, { stop: false });
        });
        d.min = 1;
      } else {
        var nx = groups[groups.indexOf(el) + 1];
        d.h = nx ? nx.getBoundingClientRect().top - r.top : r.height;
        groups.forEach(function (g) { add(g, { stop: !g.classList.contains('is-fixed'), g: g.getAttribute('data-g') }); });
        d.min = 0; d.max = d.stops.length;
      }
      wait.forEach(function (w) { w.si = d.stops.length; });
      if (d.max == null) d.max = d.stops.length;
      /* 떠오르는 것은 복사본이다. 원래 줄은 자리만 차지한 채 투명해진다 (분류 안쪽은 넘치는 부분을 잘라 내기 때문) */
      var ghost = d.ghost = document.createElement('div'), copy = el.cloneNode(true);
      ghost.className = 'drag-ghost'; copy.style.margin = '0';
      ghost.style.left = r.left + 'px'; ghost.style.top = r.top + 'px'; ghost.style.width = r.width + 'px'; ghost.style.height = r.height + 'px';
      ghost.appendChild(copy); document.body.appendChild(ghost);
      el.style.opacity = '0';                                  /* visibility 는 안쪽에서 다시 켜는 곳이 있어 쓰지 않는다 */
      document.documentElement.setAttribute('data-sorting', a.kind);
      try { getSelection().removeAllRanges(); } catch (x) {}
      ghost.getBoundingClientRect(); ghost.classList.add('is-up');
      this.sort = d;
      if (this.state.menu || this.state.settings) this.setState({ menu: null, settings: false });
      var self = this;
      (function loop() {                                        /* 목록 위아래 끝에 가까이 가면 저절로 스크롤한다 */
        if (self.sort !== d || d.ending) return;
        var b = list.getBoundingClientRect(), edge = 36, v = 0;
        if (d.y < b.top + edge) v = -Math.min(1, (b.top + edge - d.y) / edge);
        else if (d.y > b.bottom - edge) v = Math.min(1, (d.y - (b.bottom - edge)) / edge);
        if (v) { var t = list.scrollTop; list.scrollTop = t + v * 9; if (list.scrollTop !== t) self.sortUpdate(); }
        d.raf = requestAnimationFrame(loop);
      })();
      this.sortUpdate();
    }
    sortUpdate(force) {
      var d = this.sort; if (!d || (d.ending && force == null)) return;
      var lr = d.list.getBoundingClientRect(), base = d.list.scrollTop - lr.top;
      var top = Math.max(lr.top, Math.min(lr.bottom - Math.min(d.h, 36), d.y - d.grab));   /* 목록 밖으로는 나가지 않는다 */
      if (force == null) {
        var dx = Math.max(-10, Math.min(10, (d.x - d.x0) * 0.2));
        d.ghost.style.translate = dx.toFixed(1) + 'px ' + (top - d.top0).toFixed(1) + 'px';
      }
      /* 끄는 줄을 뺀 배치에서, 가운데가 끄는 줄의 윗변보다 위에 있는 것들 다음이 놓일 자리다 */
      var p = 0, t = top + base;
      if (force != null) p = force;
      else {
        d.stops.forEach(function (o) { if (o.top - (o.after ? d.h : 0) + o.h / 2 < t) p = o.si + 1; });
        p = Math.max(d.min, Math.min(d.max, p));
      }
      if (p === d.p) return;
      d.p = p;
      var prev = d.kind === 'item' ? d.stops[p - 1] : null;
      var into = !!prev && prev.head && !prev.open;             /* 접힌 분류: 자리를 벌리지 않고 분류 줄만 강조 */
      var gap = into ? 0 : d.h;
      d.els.forEach(function (o) {
        var dy = (o.after ? -d.h : 0) + (o.si >= p ? gap : 0);
        if (dy !== o.dy) { o.dy = dy; o.el.style.translate = dy ? '0 ' + dy + 'px' : ''; }
        if (o.head) { if (into && o === prev) o.el.setAttribute('data-drop', ''); else o.el.removeAttribute('data-drop'); }
      });
      d.into = into;
    }
    sortEnd(cancel) {
      var d = this.sort, self = this; if (!d || d.ending) return;
      if (cancel) this.sortUpdate(d.p0);
      d.ending = true; cancelAnimationFrame(d.raf); this.sortDisarm();
      var lr = d.list.getBoundingClientRect(), base = d.list.scrollTop - lr.top, p = d.p, prev = d.stops[p - 1], dest;
      if (d.kind === 'item') dest = prev.top + prev.dy + (d.into ? 0 : prev.h);
      else { var at = d.els.filter(function (o) { return o.si >= p; })[0]; dest = at ? at.top + at.dy - d.h : d.top0 + base; }
      d.ghost.classList.add('is-settling'); d.ghost.classList.remove('is-up');
      if (d.into) d.ghost.classList.add('is-into');
      d.ghost.style.translate = '0 ' + (dest - base - d.top0).toFixed(1) + 'px';
      function clean() {
        document.documentElement.removeAttribute('data-sorting');   /* 전환을 먼저 끄고 자리를 되돌린다 */
        d.els.forEach(function (o) { o.el.style.translate = ''; if (o.head) o.el.removeAttribute('data-drop'); });
        d.el.style.opacity = '';
        if (d.ghost.parentNode) d.ghost.parentNode.removeChild(d.ghost);
        self.sort = null;
      }
      this.tm.sort = setTimeout(function () {
        if (p === d.p0) { clean(); return; }
        if (d.kind === 'item') {
          var nx = d.stops[p], before = prev.head && !prev.open ? null : (nx && !nx.head && nx.g === prev.g ? nx.id : null);
          self.move(d.id, prev.g, before, true, clean);
        } else {
          self.moveGroup(d.id, d.stops[p] ? d.stops[p].g : null, true, clean);
        }
      }, ms(BASE));
    }
    toggleGroup(id, closed) {
      var c = Object.assign({}, this.state.closed); c[id] = closed;
      if (id !== DONE) { this.setState({ closed: c }); return; }
      /* 접을 때는 접히는 동작이 끝난 뒤에 줄을 치운다 */
      var self = this;
      clearTimeout(this.tm.doneRows);
      if (closed) { this.setState({ closed: c }); this.tm.doneRows = setTimeout(function () { self.setState({ doneRows: false }); }, ms(SLOW)); }
      else this.setState({ closed: c, doneRows: true });
    }
    vanishGroup(id) {
      var self = this, g = Object.assign({}, this.state.gLeaving); g[id] = true;
      this.setState({ menu: null, target: this.state.target === id ? null : this.state.target, gLeaving: g });
      this.tm[id] = setTimeout(function () {
        var st = self.state, l = Object.assign({}, st.gLeaving); delete l[id];
        self.setState({ gLeaving: l, groups: st.groups.filter(function (x) { return x.id !== id; }), items: st.items.filter(function (i) { return i.g !== id; }) });
      }, ms(SLOW));
    }

    /* ---------- 상세 ---------- */
    openDetail(i) {
      var self = this;
      this.setState({ opening: true });
      this.tm.open = setTimeout(function () {
        self.setState({ opening: false, openId: i.id, subDraft: '', subAdding: false, dueText: i.due ? i.due.slice(5, 7) + i.due.slice(8, 10) : '' });
      }, ms(QUICK));
    }
    /* 메모 칸을 손으로 늘리거나 줄였으면 그 높이를 이 할 일에 적어 둔다 */
    keepNoteHeight() {
      var el = document.querySelector('.detail textarea'), id = this.state.openId;
      if (!el || !id) return;
      var cur = this.state.items.find(function (i) { return i.id === id; });
      if (!cur) return;
      var h = el.offsetHeight;
      if (h && (cur.noteH || el.style.height) && Math.abs(h - (cur.noteH || 0)) > 1) this.upd(id, { noteH: h });
    }
    closeDetail(after) {
      var self = this;
      this.keepNoteHeight();
      this.setState({ closing: true });
      this.tm.close = setTimeout(function () {
        self.setState(Object.assign({ openId: null, closing: false, returned: true }, after ? after() : {}));
      }, ms(QUICK));
    }

    /* ---------- 창: 끌어 옮기기, 크기 조절 (실제 이동은 호스트가 한다) ---------- */
    windowDrag(kind, e) {
      if (e.button !== 0) return;
      if (kind === 'drag' && e.target.closest('button, input')) return;
      e.preventDefault();
      if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
      /* 누른 채 움직이는 동안의 실제 이동은 호스트가 마우스 위치를 직접 읽어 처리한다 */
      var el = e.currentTarget, id = e.pointerId;
      try { el.setPointerCapture(id); } catch (x) {}
      Host.post({ type: kind + 'Start' });
      function end() {
        el.removeEventListener('pointerup', end); el.removeEventListener('pointercancel', end);
        try { el.releasePointerCapture(id); } catch (x) {}
        Host.post({ type: kind + 'End' });
      }
      el.addEventListener('pointerup', end); el.addEventListener('pointercancel', end);
    }
    openMenu(e, kind, id, w, h) {
      e.preventDefault();
      this.setState({ menu: { kind: kind, id: id, x: Math.max(6, Math.min(e.clientX, innerWidth - w)), y: Math.max(6, Math.min(e.clientY, innerHeight - (h || 48))) } });
    }

    /* ---------- 화면 ---------- */
    renderRow(i) {
      var self = this, s = this.state;
      var lv = s.leaving[i.id] || 0;
      var struck = (i.done && lv !== 3 && lv !== 5) || lv === 1 || lv === 2;
      var gone = lv === 2 || lv === 5;
      var doneSubs = i.subs.filter(function (x) { return x.done; }).length;
      var dd = i.due ? dday(i.due) : null;
      var editing = !!s.edit && s.edit.kind === 'item' && s.edit.id === i.id;
      function toggle(e) {
        if (lv === 1) self.uncomplete(i.id);
        else if (lv) e.target.checked = struck;      /* 애니메이션 중에는 무시하고 표시만 되돌린다 */
        else if (i.done) self.restore(i.id);
        else self.complete(i.id);
      }
      return html`
        <div key=${i.id} data-id=${i.id} class=${'row' + (gone ? ' is-gone' : '') + (lv === 4 ? ' grow' : '')}>
          <div class="clip">
            <div class=${'row-main' + (i.done ? '' : ' can-drag')}
              onPointerDown=${function (e) { if (!i.done && !lv && !editing && !e.target.closest('input')) self.sortArm(e, 'item', i.id); }}
              onContextMenu=${function (e) { if (editing || self.sort) { e.preventDefault(); return; } self.sortDisarm(); self.openMenu(e, 'item', i.id, 88, 78); }}>
              <input type="checkbox" aria-label="완료" checked=${struck} onChange=${toggle} />
${editing ? this.editInput(i.text) : html`              <button class="row-btn" onClick=${function () { self.openDetail(i); }}>
                <span class=${'row-text' + (struck ? ' is-struck' : '')}><span>${i.text}</span></span>
                ${dd && !i.done ? html`<span class=${'due' + (dd.n < 0 ? ' is-late' : '') + (struck ? ' is-hidden' : '')}>${dd.label}</span>` : null}
                ${i.subs.length ? html`<span class="subcount">${doneSubs}/${i.subs.length}</span>` : null}
              </button>`}
            </div>
          </div>
        </div>`;
    }

    renderGroup(g, items, fixed) {
      var self = this, s = this.state;
      var open = !s.closed[g.id];
      var adding = s.target === g.id;
      var cls = 'grp' + (open ? ' is-open' : '') + (fixed ? ' is-fixed' : '') + (s.gLeaving[g.id] ? ' is-leaving' : '') + (s.leaving[g.id] === 4 ? ' grow' : '');
      /* 분류 줄: 누르면 펼치고(이름은 그대로 고칠 수 있음), 누른 채 끌면 분류 순서를 바꾼다 */
      function headClick(e) {
        if (e.target.closest('button')) return;
        if (fixed) { self.toggleGroup(g.id, open); return; }
        if (!open) self.toggleGroup(g.id, false);
        var name = e.currentTarget.querySelector('.grp-name');
        if (name && document.activeElement !== name) { name.focus(); try { name.setSelectionRange(name.value.length, name.value.length); } catch (x) {} }
      }
      return html`
        <div key=${g.id} data-g=${g.id} class=${cls}>
          <div class="clip">
            <div class=${'grp-head' + (fixed ? '' : ' can-drag')} onClick=${headClick}
              onPointerDown=${function (e) { if (!fixed && !e.target.closest('button')) self.sortArm(e, 'group', g.id); }}
              onDblClick=${function (e) { var name = e.currentTarget.querySelector('.grp-name'); if (!fixed && name && !e.target.closest('button')) { name.focus(); name.select(); } }}
              onContextMenu=${function (e) { if (fixed || self.sort) e.preventDefault(); else { self.sortDisarm(); self.openMenu(e, 'group', g.id, 206); } }}>
              <button class="ib sm" aria-label="분류 접기 또는 펴기" aria-expanded=${open} onClick=${function () { self.toggleGroup(g.id, open); }}>${Icon.chev(!open)}</button>
              <input class="grp-name" aria-label="분류 이름" readOnly=${fixed} tabIndex=${fixed ? -1 : 0} value=${g.name}
                onKeyDown=${function (e) { if (isEnter(e) || e.key === 'Escape') { e.preventDefault(); e.target.blur(); } }}
                onInput=${function (e) { var v = e.target.value; self.setState({ groups: s.groups.map(function (x) { return x.id === g.id ? { id: x.id, name: v } : x; }) }); }} />
              ${fixed && Host.real ? html`<button class="ib sm" aria-label="완료 기록 폴더 열기" onClick=${function () { Host.post({ type: 'openDone' }); }}>${Icon.folder}</button>` : null}
              ${fixed ? null : html`<button class="ib sm" aria-label="이 분류에 할 일 추가" onClick=${function () { self.toggleGroup(g.id, false); self.setState({ target: g.id, draft: '' }); }}>${Icon.plus(13)}</button>`}
            </div>
            <div class="grp-body">
              <div class="grp-inner">
                ${items.map(function (i) { return self.renderRow(i); })}
                ${fixed ? null : html`
                  <div class=${'add' + (adding ? ' is-open' : '')}>
                    <div class="clip">
                      <div class="add-main">
                        <span class="ghost" aria-hidden="true"></span>
                        <input class="add-input" aria-label="새 할 일" data-add-input=${g.id} value=${adding ? s.draft : ''}
                          onInput=${function (e) { self.setState({ draft: e.target.value }); }}
                          onKeyDown=${function (e) {
                            if (e.key === 'Escape') { e.preventDefault(); self.setState({ target: null, draft: '' }); return; }
                            var v = e.target.value.trim();
                            if (!isEnter(e) || !v || !self.state.target) return;
                            self.addItem(self.state.target, v, { draft: '' });
                          }}
                          onBlur=${function (e) {
                            if (self.state.target !== g.id) return;
                            var v = e.target.value.trim();
                            if (v) self.addItem(g.id, v, { target: null, draft: '' }); else self.setState({ target: null, draft: '' });
                          }} />
                      </div>
                    </div>
                  </div>`}
              </div>
            </div>
          </div>
        </div>`;
    }

    renderDetail(cur) {
      var self = this, s = this.state;
      var group = s.groups.find(function (g) { return g.id === cur.g; });
      var bad = s.dueText.length === 4 && !cur.due;
      var hint = !s.dueText ? '' : s.dueText.length < 4 ? '월일 4자리 (예: 0105)' : cur.due ? cur.due + '  ' + dday(cur.due).label : '없는 날짜입니다';
      function addSub(v) { return cur.subs.concat([{ id: 's' + (++self.n), text: v, done: false }]); }
      return html`
        <div class=${'detail' + (s.closing ? ' is-out' : '')}>
          <div class="d-top">
            <button class="d-back" aria-label="목록으로" onClick=${function () { self.closeDetail(); }}>${Icon.back}<span>${group ? group.name : ''}</span></button>
            <span class="spacer"></span>
            <button class="d-del" onClick=${function () { self.closeDetail(function () { return { items: self.state.items.filter(function (i) { return i.id !== cur.id; }) }; }); }}>삭제</button>
          </div>
          <input class="d-title" aria-label="할 일 제목" value=${cur.text} onInput=${function (e) { self.upd(cur.id, { text: e.target.value }); }} />
          <label class="lbl">메모
            <textarea class="fld" rows="3" value=${cur.note} style=${cur.noteH ? 'height:' + cur.noteH + 'px' : ''}
              onInput=${function (e) { self.upd(cur.id, { note: e.target.value }); }}
              onPointerUp=${function () { self.keepNoteHeight(); }} onBlur=${function () { self.keepNoteHeight(); }}></textarea>
          </label>
          <div class="two">
            <label class="lbl">마감일
              <input class="fld" inputMode="numeric" maxLength="4" placeholder="MMDD" value=${s.dueText} style="font-variant-numeric: tabular-nums"
                onInput=${function (e) {
                  var v = e.target.value.replace(/\D/g, '').slice(0, 4);
                  e.target.value = v;
                  self.setState({ dueText: v });
                  self.upd(cur.id, { due: v.length === 4 ? nearest(v) : '' });
                }} />
              <span role="status" class=${'hint' + (bad ? ' is-bad' : '')}>${hint}</span>
            </label>
            <label class="lbl">이메일 제목
              <input class="fld" value=${cur.mail} onInput=${function (e) { self.upd(cur.id, { mail: e.target.value }); }} />
            </label>
          </div>
          <div>
            <div class="sub-head">
              <span>하위 체크리스트</span>
              <button class="ib sm" aria-label="하위 항목 추가" onClick=${function () { self.setState({ subAdding: true, subDraft: '' }); }}>${Icon.plus(13)}</button>
            </div>
            ${cur.subs.map(function (x) {
              var editing = !!s.edit && s.edit.kind === 'sub' && s.edit.id === x.id;
              function toggle() { self.upd(cur.id, { subs: cur.subs.map(function (y) { return y.id === x.id ? Object.assign({}, y, { done: !y.done }) : y; }) }); }
              if (editing) {
                return html`
                  <div key=${x.id} class="sub-row">
                    <input type="checkbox" aria-label="완료" checked=${x.done} onChange=${toggle} />
                    ${self.editInput(x.text)}
                  </div>`;
              }
              return html`
                <label key=${x.id} class=${'sub-row' + (x.done ? ' is-done' : '')} onContextMenu=${function (e) { self.openMenu(e, 'sub', x.id, 88, 78); }}>
                  <input type="checkbox" checked=${x.done} onChange=${toggle} />
                  <span>${x.text}</span>
                </label>`;
            })}
            ${s.subAdding ? html`
              <div class="sub-add">
                <span class="ghost" aria-hidden="true"></span>
                <input class="add-input" aria-label="새 하위 항목" data-sub-input value=${s.subDraft}
                  onInput=${function (e) { self.setState({ subDraft: e.target.value }); }}
                  onKeyDown=${function (e) {
                    if (e.key === 'Escape') { e.preventDefault(); self.setState({ subAdding: false, subDraft: '' }); return; }
                    var v = e.target.value.trim();
                    if (!isEnter(e) || !v) return;
                    self.setState({ subDraft: '' });
                    self.upd(cur.id, { subs: addSub(v) });
                    setTimeout(function () { self.reveal('[data-sub-input]'); }, 30);
                  }}
                  onBlur=${function (e) {
                    if (!self.state.subAdding) return;
                    var v = e.target.value.trim();
                    self.setState({ subAdding: false, subDraft: '' });
                    if (v) self.upd(cur.id, { subs: addSub(v) });
                  }} />
              </div>` : null}
          </div>
        </div>`;
    }

    render() {
      var self = this, s = this.state;
      var cur = s.items.find(function (i) { return i.id === s.openId; }) || null;
      var menu = s.menu, info = this.props.info;
      var menuLabel = '삭제';
      if (menu && menu.kind === 'group') {
        var cnt = s.items.filter(function (i) { return i.g === menu.id; }).length;
        menuLabel = cnt ? '분류 삭제 (할 일 ' + cnt + '개 포함)' : '분류 삭제';
      }
      return html`
        <div class="w">
          <header class="bar" onPointerDown=${function (e) { self.windowDrag('drag', e); }}>
            ${cur ? null : html`<button class="ib" aria-label="분류 추가" onClick=${function () { self.addGroup(); }}>${Icon.plus(14)}</button>`}
            <span class="spacer"></span>
            <input type="range" class="op" aria-label="투명도" min="30" max="100" step="5" value=${s.op}
              onInput=${function (e) {
                var v = Number(e.target.value);
                self.setState({ op: v });
                if (Host.real) Host.post({ type: 'opacity', value: v }); else document.documentElement.style.opacity = v / 100;
              }} />
            <button class="ib" aria-label="설정" aria-expanded=${s.settings} onClick=${function () { self.setState({ settings: !s.settings, menu: null }); }}>${Icon.sliders}</button>
            <button class=${'ib' + (s.pinned ? ' is-on' : '')} aria-label="항상 위에 고정" aria-pressed=${s.pinned}
              onClick=${function () { var v = !s.pinned; self.setState({ pinned: v }); Host.post({ type: 'pin', value: v }); }}>${Icon.pin}</button>
            <button class="ib" aria-label="트레이로 숨기기" onClick=${function () { self.setState({ menu: null, settings: false }); Host.post({ type: 'hide' }); }}>${Icon.minus}</button>
          </header>

          ${cur ? this.renderDetail(cur) : html`
            <div class=${'list' + (s.opening ? ' is-out' : s.returned ? ' is-back' : '')}>
              ${s.groups.map(function (g) {
                return self.renderGroup(g, s.items.filter(function (i) { return i.g === g.id && !i.done; }), false);
              })}
              ${this.renderGroup({ id: DONE, name: '완료' }, s.doneRows ? s.items.filter(function (i) { return i.done; }) : [], true)}
            </div>`}

          ${menu ? html`
            <div class="menu-layer">
              <button class="menu-back" aria-label="메뉴 닫기" onClick=${function () { self.setState({ menu: null }); }} onContextMenu=${function (e) { e.preventDefault(); self.setState({ menu: null }); }}></button>
              <div class="menu" role="menu" style=${'left:' + menu.x + 'px;top:' + menu.y + 'px'}>
${menu.kind === 'group' ? null : html`
                  <button class="menu-item" role="menuitem" data-menu-item onClick=${function () {
                    self.setState({ menu: null, edit: menu.kind === 'item' ? { kind: 'item', id: menu.id } : { kind: 'sub', id: menu.id, parent: cur ? cur.id : null } });
                  }}>${Icon.pencil}수정</button>`}
                <button class="menu-item is-danger" role="menuitem" data-menu-item=${menu.kind === 'group' ? true : null} onClick=${function () {
                  if (menu.kind === 'item') self.vanishItem(menu.id);
                  else if (menu.kind === 'sub') { if (cur) self.upd(cur.id, { subs: cur.subs.filter(function (y) { return y.id !== menu.id; }) }); self.setState({ menu: null }); }
                  else self.vanishGroup(menu.id);
                }}>${Icon.trash}${menuLabel}</button>
              </div>
            </div>` : null}

          ${s.settings ? html`
            <div class="menu-layer">
              <button class="menu-back" aria-label="설정 닫기" onClick=${function () { self.setState({ settings: false }); }}></button>
              <div class="menu settings" role="group" aria-label="설정">
                <div class="settings-row">
                <span class="settings-label">글자 크기</span>
                <button class="ib sm" aria-label="글자 작게" disabled=${s.fz <= FZ_MIN} onClick=${function () { self.setState({ fz: clampFz(s.fz - FZ_STEP) }); }}>${Icon.minus}</button>
                <span class="settings-value" role="status">${s.fz}%</span>
                <button class="ib sm" aria-label="글자 크게" disabled=${s.fz >= FZ_MAX} onClick=${function () { self.setState({ fz: clampFz(s.fz + FZ_STEP) }); }}>${Icon.plus(14)}</button>
                </div>
                ${info && info.version ? html`<div class="settings-note">버전 ${info.version}${s.sha ? ' (' + s.sha + ')' : ''} · ${CHECK[s.check] || CHECK.none}</div>` : null}
              </div>
            </div>` : null}

          <div class="grip" role="img" aria-label="창 크기 조절" onPointerDown=${function (e) { self.windowDrag('resize', e); }}>${Icon.grip}</div>
        </div>`;
    }
  }

  function start(data, info) { render(html`<${App} data=${data} info=${info} />`, document.getElementById('root')); }

  /* 기본 우클릭 메뉴는 쓰지 않는다 (입력칸 제외) */
  document.addEventListener('contextmenu', function (e) { if (!e.target.closest('input, textarea')) e.preventDefault(); });

  if (Host.real) {
    var started = false;
    Host.on(function (m) { if (m && m.type === 'init' && !started) { started = true; start(m.data, { version: m.version, sha: m.sha, check: m.check }); } });
    Host.post({ type: 'ready' });
  } else {
    var saved = null;
    try { saved = JSON.parse(localStorage.getItem('todo-widget')); } catch (x) {}
    start(saved);
  }
})();
