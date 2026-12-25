// Exercise the real ETS implementation at the filesystem and Form Kit boundaries.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');
const flush = () => new Promise(resolve => setImmediate(resolve));
const copy = value => JSON.parse(JSON.stringify(value));

function harness() {
  const contents = new Map();
  contents.set('/private/appdata.json', JSON.stringify({ settings: { authorizationRequired: false } }));
  const handles = new Map();
  const updates = [];
  let nextFd = 1;
  let updateHandler = async () => {};
  const fs = {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4, READ_ONLY: 0 },
    openSync(filename, flags) {
      if (flags === 0 && !contents.has(filename)) throw new Error('Missing file');
      if (flags !== 0) contents.set(filename, '');
      const file = { fd: nextFd++, filename };
      handles.set(file.fd, file);
      return file;
    },
    writeSync(fd, text) { contents.set(handles.get(fd).filename, text); },
    closeSync(file) { assert.ok(handles.delete(file.fd), 'Descriptor closes once'); },
    renameSync(from, to) { contents.set(to, contents.get(from)); contents.delete(from); },
    readTextSync(filename) {
      if (!contents.has(filename)) throw new Error('Missing file');
      return contents.get(filename);
    },
    statSync(fd) { return { size: contents.get(handles.get(fd).filename).length }; },
  };
  class FormExtensionAbility { context = { filesDir: '/private' }; }
  const context = vm.createContext({
    fs, FormExtensionAbility,
    formInfo: { FormParam: { IDENTITY_KEY: 'id', DIMENSION_KEY: 'size', NAME_KEY: 'name', FORM_LOCATION_KEY: 'location', TEMPORARY_KEY: 'temporary' } },
    formBindingData: { createFormBindingData: data => ({ data: copy(data) }) },
    formProvider: {
      async updateForm(id, binding) {
        updates.push({ id, data: copy(binding.data) });
        return updateHandler(id, binding);
      },
    },
  });
  const names = ['ReadingWidgetData', 'ReadingWidgetStore', 'ReadingWidgetService', 'ReadingFormAbility'];
  for (const name of names) {
    const filename = path.resolve(__dirname, `../../ohos/entry/src/main/ets/widget/${name}.ets`);
    const source = readFileSync(filename, 'utf8')
      .replace(/^import\s[\s\S]*?;\r?$/gm, '')
      .replace(/\bexport\s+(?:default\s+)?(?=class|function)/g, '');
    vm.runInContext(stripTypeScriptTypes(source, { mode: 'strip', sourceUrl: filename }), context, { filename });
  }
  vm.runInContext('Object.assign(globalThis, { ReadingWidgetStore, ReadingWidgetService, ReadingFormAbility, parseReadingWidgetData });', context);
  function call(service, method, args) {
    const replies = [];
    service.onMethodCall({ method, args }, {
      success(value) { replies.push({ success: value }); },
      error(code) { replies.push({ error: code }); },
      notImplemented() { replies.push({ unimplemented: true }); },
    });
    return replies;
  }
  return { context, contents, handles, updates, call, setUpdateHandler: handler => updateHandler = handler };
}

function snapshot(count = 6, kind = 'history') {
  return JSON.stringify({ kind, locked: false, title: 'Recent reading', emptyText: 'Open VeneraX',
    items: Array.from({ length: count }, (_, i) => ({
      id: `book/${i}?one=1&two=2`, type: 41, title: `Book ${i}`, progress: 'Chapter 2 · Page 7',
      coverPath: `/private/reading_widget_covers/cover-${i}.png`, uri: 'https://untrusted.invalid',
    })),
  });
}

test('bounds images for API 17 and reconstructs destinations from comic identity', () => {
  const h = harness();
  const parsed = h.context.parseReadingWidgetData(snapshot());
  assert.equal(parsed.items.length, 5);
  const uri = new URL(parsed.items[0].uri);
  assert.equal(uri.protocol, 'venerax:');
  assert.equal(uri.hostname, 'reading-widget');
  assert.equal(uri.searchParams.get('id'), 'book/0?one=1&two=2');
  assert.equal(uri.searchParams.get('type'), '41');
  assert.throws(() => h.context.parseReadingWidgetData('{"items":null}'));
});

test('old snapshots and optional reading metadata remain compatible', () => {
  const h = harness();
  const legacy = h.context.parseReadingWidgetData(snapshot(1));
  assert.equal(legacy.items[0].pageProgress, -1);
  assert.equal(legacy.items[0].sourceName, '');
  const data = JSON.parse(snapshot(1));
  Object.assign(data.items[0], { sourceName: 'My source', badge: 'New', pageProgress: 120 });
  const parsed = h.context.parseReadingWidgetData(JSON.stringify(data));
  assert.equal(parsed.items[0].sourceName, 'My source');
  assert.equal(parsed.items[0].badge, 'New');
  assert.equal(parsed.items[0].pageProgress, 100);
  data.items[0].pageProgress = '35';
  assert.equal(h.context.parseReadingWidgetData(JSON.stringify(data)).items[0].pageProgress, -1);
});

test('real bindings disable previews and fit one, three or five books to the form', () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.save(snapshot());
  for (const [dimension, count] of [[2, 1], [3, 3], [4, 5]]) {
    store.register('16', dimension);
    const binding = store.binding('16');
    assert.equal(binding.data.data.preview, false);
    assert.equal(binding.data.data.items.length, count);
    binding.close();
  }
  h.contents.delete('/private/reading_widget_privacy.json');
  const locked = store.binding('16');
  assert.equal(locked.data.data.preview, false);
  assert.equal(locked.data.data.items.length, 0);
  locked.close();
});

test('published forms and snapshots survive a new store instance', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.register('12', 4);
  store.save(snapshot());
  const restarted = new h.context.ReadingWidgetStore('/private');
  assert.equal(restarted.hasWidgets(), true);
  await restarted.updateAll();
  assert.equal(h.updates[0].id, '12');
  assert.equal(h.updates[0].data.items.length, 5);
  restarted.remove('12');
  assert.equal(store.hasWidgets(), false);
});

test('image descriptors stay open through transfer and close on rejection', async () => {
  const h = harness();
  h.contents.set('/private/reading_widget_covers/cover-0.png', 'image');
  const store = new h.context.ReadingWidgetStore('/private');
  store.register('14', 2);
  store.save(snapshot(1));
  h.setUpdateHandler(async (_id, binding) => {
    assert.equal(h.handles.size, 1);
    assert.equal(binding.data.items[0].image, 'memory://cover-0.png');
    assert.ok(h.handles.has(binding.data.formImages['cover-0.png']));
    throw new Error('Host temporarily unavailable');
  });
  await assert.rejects(store.update('14'));
  assert.equal(h.handles.size, 0);
});

test('foreign paths never open a descriptor and missing images remain placeholders', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.register('15', 4);
  const input = JSON.parse(snapshot(3));
  input.items[0].coverPath = '/private/reading_widget_covers/../appdata.json';
  input.items[1].coverPath = '/outside/cover.png';
  h.contents.set('/outside/cover.png', 'private data');
  store.save(JSON.stringify(input));
  await store.update('15');
  assert.deepEqual(copy(h.updates[0].data.formImages), {});
  assert.ok(h.updates[0].data.items.every(item => item.image === ''));
  assert.equal(h.handles.size, 0);
});

test('a replaced cover receives a new memory name so ArkUI reloads the image', async () => {
  const h = harness();
  h.contents.set('/private/reading_widget_covers/cover-0.png', 'old image');
  h.contents.set('/private/reading_widget_covers/replacement.png', 'new image');
  const store = new h.context.ReadingWidgetStore('/private');
  store.register('16', 2);
  store.save(snapshot(1));
  await store.update('16');
  const next = JSON.parse(snapshot(1));
  next.items[0].coverPath = '/private/reading_widget_covers/replacement.png';
  store.save(JSON.stringify(next));
  await store.update('16');
  assert.notEqual(h.updates[0].data.items[0].image, h.updates[1].data.items[0].image);
  assert.equal(h.updates[1].data.items[0].image, 'memory://replacement.png');
  assert.equal(h.handles.size, 0);
});

test('initial form image descriptors are released when the extension stops', () => {
  const h = harness();
  h.contents.set('/private/reading_widget_covers/cover-0.png', 'image');
  new h.context.ReadingWidgetStore('/private').save(snapshot(1));
  const ability = new h.context.ReadingFormAbility();
  const binding = ability.onAddForm({ parameters: { id: '18', size: 3 } });
  assert.equal(binding.data.dimension, 3);
  assert.equal(h.handles.size, 1);
  ability.onStop();
  assert.equal(h.handles.size, 0);
});

test('a queued privacy change is delivered after an older in-flight update', async () => {
  const h = harness();
  new h.context.ReadingWidgetStore('/private').register('19', 4);
  const service = new h.context.ReadingWidgetService('/private');
  let release;
  h.setUpdateHandler(() => new Promise(resolve => { release = resolve; }));
  const first = h.call(service, 'update', snapshot(1));
  await flush();
  assert.equal(h.updates[0].data.items.length, 1);
  const masked = h.call(service, 'update', JSON.stringify({ kind: 'history', locked: true, title: 'Recent reading', emptyText: 'Open VeneraX', items: [] }));
  h.setUpdateHandler(async () => {});
  release();
  await flush();
  await flush();
  assert.deepEqual(h.updates.at(-1).data.items, []);
  assert.equal(first.length, 1);
  assert.equal(masked.length, 1);
  assert.equal(h.handles.size, 0);
});

test('one unavailable form does not stop other forms from refreshing', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.register('21', 2);
  store.register('22', 4);
  store.save(snapshot(1));
  h.setUpdateHandler(async id => { if (id === '21') throw new Error('Removed'); });
  await store.updateAll();
  assert.deepEqual(h.updates.map(update => update.id), ['21', '22']);
});

test('a restarted form hides a stale snapshot when the persisted app lock is enabled', () => {
  const h = harness();
  h.contents.set('/private/reading_widget_covers/cover-0.png', 'image');
  new h.context.ReadingWidgetStore('/private').save(snapshot(1));
  h.contents.set('/private/appdata.json', JSON.stringify({ settings: { authorizationRequired: true } }));
  const binding = new h.context.ReadingFormAbility().onAddForm({ parameters: { id: '25', size: 2 } });
  assert.deepEqual(copy(binding.data.items), []);
  assert.deepEqual(copy(binding.data.formImages), {});
  assert.equal(h.handles.size, 0);
});

test('missing or unreadable privacy settings never expose the persisted snapshot', () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.register('26', 2);
  store.save(snapshot(1));
  for (const value of [undefined, '{invalid', '{}', '{"settings":{}}']) {
    if (value === undefined) h.contents.delete('/private/appdata.json');
    else h.contents.set('/private/appdata.json', value);
    const binding = store.binding('26');
    assert.deepEqual(copy(binding.data.data.items), []);
    binding.close();
  }
});

test('a delayed extension update cannot restore content after the app enables its lock', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.register('27', 2);
  store.save(snapshot(1));
  let release;
  h.setUpdateHandler(() => new Promise(resolve => { release = resolve; }));
  const pending = new h.context.ReadingWidgetStore('/private').update('27');
  h.contents.set('/private/appdata.json', JSON.stringify({ settings: { authorizationRequired: true } }));
  h.setUpdateHandler(async () => {});
  await store.update('27');
  release();
  await pending;
  assert.deepEqual(h.updates.at(-1).data.items, []);
  assert.equal(h.handles.size, 0);
});

test('form names select independent snapshots and resizing preserves the kind', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  const ability = new h.context.ReadingFormAbility();
  const kinds = ['history', 'following', 'updates', 'local'];
  for (const [index, kind] of kinds.entries()) {
    store.save(snapshot(index + 1, kind));
    const data = ability.onAddForm({ parameters: { id: String(30 + index), size: 4, name: 'reading_' + kind } }).data;
    assert.equal(data.kind, kind);
    assert.equal(data.items.length, index + 1);
    assert.equal(data.uri, 'venerax://reading-widget/' + kind);
    assert.equal(store.hasWidgets(kind), true);
    const path = kind === 'history' ? '/read' : '/' + kind + '/read';
    assert.equal(new URL(data.items[0].uri).pathname, path);
  }
  ability.onSizeChanged('33', 2, {});
  await flush();
  assert.equal(h.updates.at(-1).data.kind, 'local');
  assert.equal(h.updates.at(-1).data.items.length, 1);
  store.save(JSON.stringify({ kind: 'history', locked: true, items: [] }));
  await store.updateAll();
  assert.ok(h.updates.slice(-4).every(update => update.data.items.length === 0));
  ability.onStop();
});

test('an interrupted lock and unlock cannot resurrect another card kind', () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.save(snapshot(2, 'following'));
  store.save(JSON.stringify({ kind: 'history', locked: true, items: [] }));
  // Only one of Dart's four unlock messages reached the native process.
  new h.context.ReadingWidgetStore('/private').save(snapshot(1, 'history'));
  const ability = new h.context.ReadingFormAbility();
  const data = ability.onAddForm({ parameters: { id: '39', size: 4, name: 'reading_following' } }).data;
  assert.deepEqual(copy(data.items), []);
  assert.equal(data.kind, 'following');
  ability.onStop();
});

test('the gallery previews each card and size without counting it as a desktop widget', () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  const ability = new h.context.ReadingFormAbility();
  h.contents.set('/private/reading_widget_covers/cover-0.png', 'image');
  for (const kind of ['history', 'following', 'updates', 'local']) {
    store.save(snapshot(5, kind));
    for (const [size, count] of [[2, 1], [3, 3], [4, 5]]) {
      const data = ability.onAddForm({ parameters: {
        id: '42', name: 'reading_' + kind, location: 2, temporary: true, size,
      } }).data;
      assert.equal(data.preview, true);
      assert.equal(data.kind, kind);
      assert.equal(data.items.length, count);
      assert.equal(data.items[0].title, 'Book 0');
      assert.equal(data.items[0].progress, 'Chapter 2 · Page 7');
      assert.equal(data.items[0].image, 'memory://cover-0.png');
      assert.ok(h.handles.has(data.formImages['cover-0.png']));
      assert.equal(h.handles.size, 1);
      assert.equal(store.hasWidgets(), false);
    }
  }
  ability.onRemoveForm('42');
  assert.equal(h.handles.size, 0);
});

test('gallery forms refresh after restart, resize and move between the gallery and desktop', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.save(snapshot());
  const ability = new h.context.ReadingFormAbility();
  for (const location of [1, 2, 4, 5]) {
    const data = ability.onAddForm({ parameters: { id: String(location), size: 3, name: 'reading_history', location } }).data;
    assert.equal(data.preview, true);
    assert.equal(data.dimension, 3);
    assert.equal(data.items.length, 3);
  }
  assert.equal(store.hasWidgets(), false);
  const next = JSON.parse(snapshot());
  next.items[0].progress = 'Page 8';
  const service = new h.context.ReadingWidgetService('/private');
  const result = h.call(service, 'update', JSON.stringify(next));
  await flush();
  assert.deepEqual(result, [{ success: null }]);
  assert.equal(h.updates.length, 4);
  assert.ok(h.updates.every(update => update.data.preview && update.data.items[0].progress === 'Page 8'));
  ability.onSizeChanged('2', 4, {});
  await flush();
  assert.equal(h.updates.at(-1).data.preview, true);
  assert.equal(h.updates.at(-1).data.items.length, 5);
  ability.onFormLocationChanged('2', 0);
  await flush();
  assert.equal(h.updates.at(-1).data.preview, false);
  assert.equal(h.updates.at(-1).data.items.length, 5);
  assert.equal(store.hasWidgets(), true);
  ability.onFormLocationChanged('2', 2);
  await flush();
  assert.equal(h.updates.at(-1).data.items.length, 5);
  assert.equal(h.updates.at(-1).data.preview, true);
  assert.equal(store.hasWidgets(), false);
  ability.onStop();
  assert.equal(h.handles.size, 0);
});

test('gallery detection works when the runtime omits the location enum constant', () => {
  const h = harness();
  delete h.context.formInfo.FormParam.FORM_LOCATION_KEY;
  const store = new h.context.ReadingWidgetStore('/private');
  store.save(snapshot());
  const ability = new h.context.ReadingFormAbility();
  const data = ability.onAddForm({ parameters: {
    id: '46', size: 3, name: 'reading_history',
    'ohos.extra.param.key.form_location': 2,
  } }).data;
  assert.equal(data.preview, true);
  assert.equal(data.items.length, 3);
  assert.equal(store.hasWidgets(), false);
  ability.onStop();
});

test('temporary previews become real cards only after casting and still obey app privacy', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.save(snapshot());
  const ability = new h.context.ReadingFormAbility();
  const data = ability.onAddForm({ parameters: { id: '45', size: 2, temporary: true } }).data;
  assert.equal(data.preview, true);
  assert.deepEqual(data.items, []);
  await store.updateAll();
  assert.deepEqual(h.updates.at(-1).data.items, []);
  h.contents.delete('/private/appdata.json');
  ability.onCastToNormalForm('45');
  await flush();
  assert.equal(h.updates.at(-1).data.preview, false);
  assert.equal(h.updates.at(-1).data.items.length, 0);
  ability.onStop();
});

test('legacy previews and reused IDs need a confirmed gallery location to show content', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.save(snapshot());
  h.contents.set('/private/reading_widget_forms.json', JSON.stringify([
    { id: '47', dimension: 2, kind: 'history', preview: true },
  ]));
  const ability = new h.context.ReadingFormAbility();
  ability.onSizeChanged('47', 3, {});
  await flush();
  assert.deepEqual(h.updates.at(-1).data.items, []);
  ability.onFormLocationChanged('47', 2);
  await flush();
  assert.equal(h.updates.at(-1).data.items.length, 3);
  h.context.fs.renameSync = () => { throw new Error('Unable to register the new form'); };
  const data = ability.onAddForm({ parameters: { id: '47', temporary: true, location: 6 } }).data;
  assert.equal(data.preview, true);
  assert.deepEqual(data.items, []);
  ability.onStop();
});

test('a late gallery refresh cannot put a newly added desktop widget back in preview mode', async () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.save(snapshot());
  const ability = new h.context.ReadingFormAbility();
  ability.onAddForm({ parameters: { id: '50', size: 3, location: 2, temporary: true } });
  let release;
  h.setUpdateHandler(() => new Promise(resolve => { release = resolve; }));
  const pending = store.update('50');
  h.setUpdateHandler(async () => {});
  ability.onCastToNormalForm('50');
  await flush();
  release();
  await pending;
  assert.deepEqual(h.updates.map(update => update.data.preview), [true, false, false]);
  assert.equal(h.updates.at(-1).data.items.length, 3);
  assert.equal(store.hasWidgets(), true);
  ability.onStop();
});

test('gallery previews fall back to samples when empty, locked or missing privacy data', () => {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  const ability = new h.context.ReadingFormAbility();
  h.contents.set('/private/reading_widget_covers/cover-0.png', 'image');
  const checkSample = () => {
    const data = ability.onAddForm({ parameters: { id: '48', size: 3, location: 2 } }).data;
    assert.equal(data.preview, true);
    assert.deepEqual(data.items, []);
    assert.deepEqual(data.formImages, {});
    assert.equal(data.title, '');
    assert.equal(h.handles.size, 0);
  };
  checkSample();
  store.save(snapshot(0));
  checkSample();
  store.save(snapshot());
  const file = '/private/reading_widget_history.json';
  for (const value of ['{bad', JSON.stringify({ ...JSON.parse(snapshot()), locked: true }), snapshot(1, 'local')]) {
    h.contents.set(file, value);
    checkSample();
  }
  store.save(snapshot());
  for (const value of ['true', 'invalid', undefined]) {
    if (value === undefined) h.contents.delete('/private/reading_widget_privacy.json');
    else h.contents.set('/private/reading_widget_privacy.json', value);
    checkSample();
  }
  store.save(snapshot());
  for (const value of ['{"settings":{"authorizationRequired":true}}', '{}', '{invalid', undefined]) {
    if (value === undefined) h.contents.delete('/private/appdata.json');
    else h.contents.set('/private/appdata.json', value);
    checkSample();
  }
  ability.onStop();
});

async function lockDuringGalleryRefresh(dropRegistration) {
  const h = harness();
  const store = new h.context.ReadingWidgetStore('/private');
  store.save(snapshot(1));
  const ability = new h.context.ReadingFormAbility();
  ability.onAddForm({ parameters: { id: '49', size: 2, location: 2 } });
  h.contents.set('/private/reading_widget_covers/cover-0.png', 'image');
  let release;
  h.setUpdateHandler(() => new Promise(resolve => { release = resolve; }));
  const pending = store.update('49');
  assert.equal(h.updates[0].data.items.length, 1);
  assert.equal(h.handles.size, 1);
  h.contents.set('/private/appdata.json', '{"settings":{"authorizationRequired":true}}');
  if (dropRegistration) h.contents.delete('/private/reading_widget_forms.json');
  h.setUpdateHandler(async () => {});
  release();
  await pending;
  assert.equal(h.updates.length, 2);
  if (!dropRegistration) assert.equal(h.updates[1].data.preview, true);
  assert.deepEqual(h.updates[1].data.items, []);
  assert.deepEqual(h.updates[1].data.formImages, {});
  assert.equal(h.handles.size, 0);
  ability.onStop();
}

test('locking during a gallery refresh replaces the late result and releases its covers', async () => {
  await lockDuringGalleryRefresh(false);
  await lockDuringGalleryRefresh(true);
});
