import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const source = fs.readFileSync(new URL('../Extensions/TimeInsightsChromium/worker.js', import.meta.url), 'utf8');
function event() {
  const listeners = new Set();
  return { addListener: fn => listeners.add(fn), removeListener: fn => listeners.delete(fn),
    emit: (...args) => [...listeners].forEach(fn => fn(...args)), listeners };
}
function fixture() {
  let context;
  const state = { allowed: true, permitted: true, focused: true, private: false, sensitive: false,
    now: 1000, injections: 0, queries: 0, scans: 0, reports: [], observers: [], timers: new Map(),
    url: 'https://example.com/article', frames: [], timerID: 0, ports: [], disconnected: 0 };
  const runtimeMessages = event();
  const document = { readyState: 'complete',
    querySelector: () => { state.scans++; return state.sensitive ? {} : null; },
    querySelectorAll: () => state.frames, addEventListener() {}, removeEventListener() {} };
  const chrome = {
    runtime: { onMessage: runtimeMessages, onStartup: event(), onInstalled: event(),
      sendMessage: async message => runtimeMessages.emit(message, { tab: { id: 1 } }, () => {}),
      connectNative: () => {
        const incoming = event(); state.ports.push(incoming);
        return { onMessage: incoming, onDisconnect: event(), disconnect() { state.disconnected++; },
          postMessage: message => {
            state.reports.push(message);
            queueMicrotask(() => incoming.emit({ lease: state.allowed && message.status === 'ready' ? 'lease' : '' }));
          } };
      } },
    extension: { isAllowedIncognitoAccess: async () => state.permitted },
    permissions: { contains: async () => state.permitted, onAdded: event(), onRemoved: event() },
    windows: { onFocusChanged: event(), getLastFocused: async () => ({ id: 10, focused: state.focused,
      type: 'normal', incognito: state.private }) },
    tabs: { onActivated: event(), onUpdated: event(), onRemoved: event(),
      query: async () => { state.queries++; return [{ id: 1, url: state.url, status: 'complete' }]; },
      sendMessage: async (_id, message) => {
        let response;
        runtimeMessages.emit(message, {}, value => { response = value; });
        if (!response) throw new Error('No content listener');
        return response;
      } },
    scripting: { executeScript: async ({ func }) => { state.injections++; return [{ result: func() }]; } }
  };
  context = vm.createContext({ chrome, document, URL, Date: { now: () => state.now },
    MutationObserver: class {
      constructor(callback) { this.callback = callback; state.observers.push(this); }
      observe() {} disconnect() { this.disconnected = true; }
    }, setTimeout: (fn, delay) => { const id = ++state.timerID; state.timers.set(id, { fn, delay }); return id; },
    clearTimeout: id => state.timers.delete(id), queueMicrotask });
  vm.runInContext(source, context);
  const run = code => vm.runInContext(code, context);
  return { state, chrome, run, document };
}

test('no app lease means no tab query or page injection and a slow retry', async () => {
  const { state, run } = fixture(); state.allowed = false;
  await run('inspect()');
  assert.equal(state.queries, 0); assert.equal(state.injections, 0);
  assert.ok([...state.timers.values()].some(timer => timer.delay === 10000));
  assert.ok(!state.reports.some(report => report.domain));
});
test('stable foreground page installs once and renews without rescanning', async () => {
  const { state, run } = fixture();
  await run('inspect()'); const scans = state.scans;
  state.now += 2000; await run('inspect()');
  assert.equal(state.injections, 1); assert.equal(state.scans, scans);
  assert.equal(state.reports.filter(report => report.domain === 'example.com').length, 2);
  assert.ok([...state.timers.values()].some(timer => timer.delay === 2000));
});
test('revoking the lease stops the content observer and sends no new domains', async () => {
  const { state, run } = fixture(); await run('inspect()');
  const count = state.reports.filter(report => report.domain).length;
  state.allowed = false; await run('inspect()');
  assert.equal(state.reports.filter(report => report.domain).length, count);
  assert.ok(state.observers.every(observer => observer.disconnected));
});
test('private windows are never queried or injected', async () => {
  const { state, run } = fixture(); state.private = true;
  await run('inspect()'); assert.equal(state.queries, 0); assert.equal(state.injections, 0);
  assert.ok(!state.reports.some(report => report.domain));
});
test('missing permission never requests an authorized page sample', async () => {
  const { state, run } = fixture(); state.permitted = false;
  await run('inspect()'); assert.equal(state.reports[0].status, 'permission');
  assert.equal(state.queries, 0); assert.equal(state.injections, 0);
});
test('background browser cannot sample a tab', async () => {
  const { state, run } = fixture(); state.focused = false;
  await run('inspect()'); assert.equal(state.queries, 0); assert.equal(state.injections, 0);
  assert.ok(state.reports.some(report => report.status === 'unfocused'));
});
test('login and payment paths are rejected before script injection', async () => {
  for (const url of ['https://example.com/login', 'https://example.com/checkout', 'https://paypal.com/']) {
    const { state, run } = fixture(); state.url = url;
    await run('inspect()'); assert.equal(state.injections, 0);
    assert.ok(!state.reports.some(report => report.domain));
  }
});
test('password metadata and inaccessible frames fail closed', async () => {
  for (const variant of ['password', 'frame']) {
    const { state, run } = fixture();
    if (variant === 'password') state.sensitive = true; else state.frames = [{ contentDocument: null }];
    await run('inspect()'); assert.ok(!state.reports.some(report => report.domain));
  }
});
test('a dynamically added sensitive field invalidates the old domain immediately', async () => {
  const { state, run } = fixture(); await run('inspect()');
  state.sensitive = true; state.now += 50;
  state.observers[0].callback([{ type: 'childList', addedNodes: [{ nodeType: 1, matches: () => true }], removedNodes: [] }]);
  await run('update()');
  assert.ok(state.reports.some(report => report.status === 'unfocused' && report.observed === state.now));
  assert.equal(state.reports.at(-1).domain, undefined);
});
test('ordinary text and image updates do not trigger page rescans', async () => {
  const { state, run } = fixture(); await run('inspect()');
  state.observers[0].callback([{ type: 'childList', addedNodes: [{ nodeType: 3 }], removedNodes: [] },
    { type: 'attributes', target: { matches: () => false } }]);
  state.now += 2000; await run('inspect()'); assert.equal(state.injections, 1);
});
test('an expired content lease is discarded before resampling', async () => {
  const { state, run } = fixture(); await run('inspect()');
  state.now += 6000; await run('inspect()');
  assert.equal(state.injections, 2); assert.equal(state.observers[0].disconnected, true);
});
test('URL navigation clears the old domain and validates the new document', async () => {
  const { state, chrome, run } = fixture(); await run('inspect()');
  state.url = 'https://example.org/new'; state.now += 100;
  chrome.tabs.onUpdated.emit(1, { url: state.url }); await run('update()');
  assert.ok(state.reports.some(report => report.status === 'unfocused'));
  assert.equal(state.reports.at(-1).domain, 'example.org'); assert.equal(state.injections, 2);
});

test('a replaced helper revokes its lease and reconnects with a new process', async () => {
  const { state, run } = fixture(); await run('inspect()');
  const old = state.ports[0];
  old.emit({ lease: '', restart: true });
  assert.equal(run('lastLease'), undefined);
  assert.equal(state.disconnected, 1);
  assert.ok([...state.timers.values()].some(timer => timer.delay === 0));
  await run('inspect()');
  assert.equal(state.ports.length, 2);
  assert.equal(state.reports.at(-1).domain, 'example.com');
  old.emit({ lease: 'stale' });
  assert.notEqual(run('lastLease'), 'stale');
});
