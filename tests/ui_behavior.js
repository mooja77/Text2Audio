// Behavioural check: runs the REAL web/js sources in a Node VM with fake fetch/audio/DOM.
const vm = require('vm');
const fs = require('fs');
const path = require('path');
const assert = require('assert');

const WEB = path.join(__dirname, '..', 'web', 'js');
const PLAY = '\u25b6';

function resp(ok, status, text) {
  return { ok, status, text: async () => text, blob: async () => ({}) };
}

function env(fetchImpl, playImpl, initialText) {
  const alerts = [], revoked = [], audios = [];
  let refresh = 0;
  const btn = { textContent: initialText };
  const ctx = vm.createContext({
    window: { addEventListener() {} },
    document: { getElementById: () => btn, querySelector: () => null, querySelectorAll: () => [] },
    fetch: fetchImpl,
    URL: { createObjectURL: () => 'blob:fake', revokeObjectURL: u => revoked.push(u) },
    Audio: class { constructor(u) { this.url = u; audios.push(this); } play() { return playImpl(); } },
    localStorage: { getItem() { return null; }, setItem() {}, removeItem() {} },
    console, setTimeout,
  });
  for (const f of ['app.js', 'create.js', 'voices.js']) {
    vm.runInContext(fs.readFileSync(path.join(WEB, f), 'utf8'), ctx, { filename: f });
  }
  const T2A = vm.runInContext('T2A', ctx);
  T2A.refreshHealth = async () => { refresh++; };
  T2A.alert = m => alerts.push(m);
  return { T2A, btn, alerts, revoked, audios, refreshCount: () => refresh,
    Create: vm.runInContext('Create', ctx), Voices: vm.runInContext('Voices', ctx) };
}

const okPlay = () => Promise.resolve();
const scenarios = [
  { name: 'success', fetch: async () => resp(true, 200, ''), play: okPlay, msg: null },
  { name: 'studio unavailable 409', play: okPlay, msg: /No graphics card\./,
    fetch: async () => resp(false, 409, JSON.stringify({ detail: 'No graphics card.', error: 'studio_unavailable' })) },
  { name: 'render busy 409', play: okPlay, msg: /Another audiobook/,
    fetch: async () => resp(false, 409, JSON.stringify({ detail: 'A render is already in progress' })) },
  { name: 'network rejection', play: okPlay, msg: /try again/i,
    fetch: async () => { throw new Error('boom'); } },
  { name: 'audio.play rejection', play: () => Promise.reject(new Error('x')), msg: /try again/i,
    fetch: async () => resp(true, 200, '') },
];

if (process.argv[2]) scenarios.push({
  name: 'actual model recovery 409', play: okPlay, msg: /Install Text2Audio\.bat.*repair/i,
  fetch: async () => resp(false, 409, process.argv[2]),
});

const targets = [
  { label: 'Create.preview', initial: PLAY + ' Preview',
    run: (e) => e.Create.preview(), prefix: '' },
  { label: 'Voices.sample', initial: PLAY + ' Sample',
    run: (e) => e.Voices.sample('af_heart', e.btn), prefix: 'Sample failed: ' },
];


function createFixture(fetchImpl) {
  const elements = new Map(), streams = [], opened = [];
  let start;
  const node = () => ({
    value: '', style: {}, dataset: {}, files: [], innerHTML: '', textContent: '',
    classList: { toggle() {}, add() {}, remove() {} },
    querySelectorAll: () => [], setAttribute(key, value) { this[key] = value; },
  });
  const doc = {
    getElementById(id) {
      if (!elements.has(id)) elements.set(id, node());
      return elements.get(id);
    },
    querySelector: () => null,
    querySelectorAll: () => [],
  };
  const ctx = vm.createContext({
    window: { addEventListener(event, handler) { if (event === 'DOMContentLoaded') start = handler; } },
    document: doc, fetch: fetchImpl,
    localStorage: { setItem() {}, removeItem() {} }, location: {},
    EventSource: class {
      constructor(url) { this.url = url; streams.push(this); }
      close() { this.closed = true; }
      emit(event) { this.onmessage({ data: JSON.stringify(event) }); }
    },
    File: class { constructor(parts, name) { this.name = name; this.size = parts[0].length; } },
    FormData: class { append() {} },
    Onboarding: { advanceTo() {}, complete() {} },
    Player: { mount(wrap, item) { opened.push(item.id); } },
  });
  for (const f of ['app.js', 'create.js', 'library.js']) {
    vm.runInContext(fs.readFileSync(path.join(WEB, f), 'utf8'), ctx, { filename: f });
  }
  const get = id => doc.getElementById(id);
  const [T2A, Create, Library] = vm.runInContext('[T2A, Create, Library]', ctx);
  T2A.refreshHealth = () => {};
  T2A.toast = T2A.alert = () => {};
  T2A.api = () => new Promise(() => {}); // Leave chapter reading in flight.
  doc.querySelector = selector => selector === '.tabs' ? get('tabs') : null;
  start(); // Wire the entry points, leaving the startup health request pending.
  Create.bind();
  return { get, doc, T2A, Create, Library, streams, opened };
}

async function librarySelectionBehavior(useFinishedButton) {
  const f = createFixture();
  const first = f.get('first-card');
  const second = f.get('second-card');
  first.dataset.id = 'first';
  second.dataset.id = 'second';
  f.get('libwrap').querySelectorAll = () => [first, second];
  const heading = f.get('player-heading');
  heading.focus = () => { f.doc.activeElement = heading; };
  f.get('playerwrap').querySelector = () => heading;
  const replies = new Map();
  f.T2A.api = path => path === '/api/library'
    ? Promise.resolve([{ id: 'first', chapters: [] }, { id: 'second', chapters: [] }])
    : new Promise(resolve => replies.set(path, resolve));
  await f.Library.render();
  const older = first.onclick();
  if (useFinishedButton) f.T2A.showReadyAudiobook('second');
  const newer = useFinishedButton ? f.get('open-audiobook').onclick() : second.onclick();
  replies.get('/api/library/second')({ id: 'second' });
  await newer;
  replies.get('/api/library/first')({ id: 'first' });
  await older;
  assert.deepStrictEqual(f.opened, ['second']);
  if (useFinishedButton) assert.equal(f.get('audiobook-ready').hidden, true);
}

async function exampleBehavior() {
  let finish, requests = 0;
  const f = createFixture(() => {
    requests++;
    return new Promise(resolve => { finish ||= resolve; });
  });
  const first = f.get('use-example').onclick();
  const waiting = f.get('use-example').textContent;
  f.get('use-example').onclick();
  f.doc.activeElement = f.get('f-title');
  f.Create.addFiles([{ name: 'mine.txt', size: 12 }]);
  f.get('f-title').value = 'My draft';
  f.get('f-title').oninput();
  finish(resp(true, 200, 'sample'));
  await first;
  assert.equal(f.T2A.state.files[0].name, 'mine.txt', 'late example preserves manuscript');
  assert.equal(f.get('f-title').value, 'My draft');
  assert.equal(f.doc.activeElement, f.get('f-title'));
  assert.equal(waiting, 'Loading example…');
  assert.equal(requests, 1);
  assert.match(f.get('example-status').textContent, /Your draft is still here/);
  await f.get('use-example').onclick();
  assert.equal(requests, 1, 'existing draft refuses an example');

  const empty = createFixture(async () => resp(true, 200, 'sample'));
  await empty.get('use-example').onclick();
  assert.equal(empty.T2A.state.files[0].name, 'safe-example-book.txt');
  assert.equal(empty.get('example-status').textContent, 'Example file added.');
  assert.equal(empty.T2A.state.ingestReady, false);
  assert.equal(empty.get('gen').disabled, true);

  const retry = createFixture(async () => resp(false, 404, 'missing'));
  await retry.get('use-example').onclick();
  assert.match(retry.get('example-status').textContent, /Couldn.t load the example/);
  assert.equal(retry.T2A.state.files.length, 0);
  assert.equal(retry.get('use-example')['aria-disabled'], 'false');

  let refuse;
  const later = createFixture(() => new Promise((resolve, reject) => { refuse = reject; }));
  const pending = later.get('use-example').onclick();
  later.get('book-text').value = 'My prepared text';
  later.get('book-text').oninput();
  const status = later.get('example-status').textContent;
  refuse(new Error('late'));
  await pending;
  assert.match(status, /Your draft is still here/);
  assert.equal(later.get('example-status').textContent, status);
  assert.equal(later.get('book-text').value, 'My prepared text');
}

async function completionBehavior() {
  const f = createFixture();
  const tabs = ['create', 'help', 'library'].map(name => ({
    dataset: { tab: name }, classList: { toggle() {} }, setAttribute() {},
  }));
  f.doc.querySelectorAll = selector => selector === '.tab' ? tabs :
    selector === '.tabpane' ? tabs.map(tab => {
      const pane = f.get('tab-' + tab.dataset.tab);
      pane.id = 'tab-' + tab.dataset.tab;
      return pane;
    }) : [];
  f.Library.render = () => {};
  f.get('tab-help').hidden = false;
  f.get('tab-create').hidden = true;
  f.doc.activeElement = f.get('help-search');
  f.Create.attachRender('abcdef0123');
  f.Create.attachRender('0123456789');
  f.streams[0].emit({ type: 'done', libraryId: 'stale' });
  assert.equal(f.get('tab-help').hidden, false, 'stale stream leaves Help visible');
  assert.equal(f.T2A.state.activeJob, '0123456789');
  f.streams[1].emit({ type: 'done', libraryId: 'finished' });
  assert.equal(f.get('tab-help').hidden, false, 'completion leaves Help visible');
  assert.equal(f.doc.activeElement, f.get('help-search'));
  assert.equal(f.get('ready-message').textContent, 'Audiobook ready');
  assert.equal(f.get('cancel-render')['aria-disabled'], 'true');
  let returnItem;
  f.T2A.api = () => new Promise(resolve => { returnItem = resolve; });
  const slowOpen = f.T2A.openReadyAudiobook();
  f.doc.activeElement = f.get('help-search-2');
  returnItem({ id: 'finished' });
  await slowOpen;
  assert.equal(f.get('tab-help').hidden, false);
  assert.equal(f.doc.activeElement, f.get('help-search-2'));
  assert.equal(f.get('ready-message').textContent, 'Audiobook ready');

  const paths = [];
  const heading = f.get('player-heading');
  heading.focus = () => { f.doc.activeElement = heading; };
  f.get('playerwrap').querySelector = selector => selector === 'h2' ? heading : null;
  f.T2A.api = async path => {
    paths.push(path);
    if (paths.length === 1) throw Error('unavailable');
    return { id: 'finished' };
  };
  await f.T2A.openReadyAudiobook();
  assert.equal(f.get('tab-help').hidden, false);
  assert.match(f.get('ready-message').textContent, /Couldn.t open this audiobook/);
  assert.equal(f.get('open-audiobook').textContent, 'Open audiobook');
  await f.T2A.openReadyAudiobook();
  assert.deepEqual(paths, ['/api/library/finished', '/api/library/finished']);
  assert.deepEqual(f.opened, ['finished']);
  assert.equal(f.doc.activeElement, heading);
  assert.equal(f.get('tab-library').hidden, false);
  assert.equal(f.get('audiobook-ready').hidden, true);

  const failed = createFixture();
  failed.get('audiobook-ready').hidden = true;
  failed.Create.attachRender('1111111111');
  failed.streams[0].emit({ type: 'error', friendly: 'Could not render' });
  assert.equal(failed.get('audiobook-ready').hidden, true);
  assert.equal(failed.get('pmsg').textContent, 'Could not render');
}

(async () => {
  for (const t of targets) {
    for (const s of scenarios) {
      const where = `${t.label} / ${s.name}`;
      const e = env(s.fetch, s.play, t.initial);
      await t.run(e);
      assert.strictEqual(e.refreshCount(), 1, where + ': health must be refreshed exactly once');
      assert.strictEqual(e.btn.textContent, t.initial, where + ': button must be restored');
      if (s.msg === null) {
        assert.deepStrictEqual(e.alerts, [], where + ': no error expected');
        assert.strictEqual(e.audios.length, 1, where + ': audio played');
        assert.strictEqual(typeof e.audios[0].onended, 'function', where + ': cleanup hook set');
        e.audios[0].onended();
        assert.deepStrictEqual(e.revoked, ['blob:fake'], where + ': object URL revoked');
      } else {
        assert.strictEqual(e.alerts.length, 1, where + ': one actionable error');
        assert.match(e.alerts[0], s.msg, where + ': error text');
        if (t.prefix) assert.ok(e.alerts[0].startsWith(t.prefix), where + ': prefix');
      }
    }
  }
  await exampleBehavior();
  await completionBehavior();
  const selectionResults = await Promise.allSettled([
    librarySelectionBehavior(true), librarySelectionBehavior(false),
  ]);
  const failures = selectionResults.flatMap((result, index) => result.status === 'rejected'
    ? [new Error(['Finished-book button', 'Two Library clicks'][index], { cause: result.reason })]
    : []);
  if (failures.length) throw new AggregateError(failures, 'Library selection');
  console.log('ui behaviour ok');
})().catch(err => { console.error(err); process.exit(1); });
