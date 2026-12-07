const { test } = require('node:test');
const assert = require('node:assert/strict');
const { mkdtemp, writeFile, rm } = require('node:fs/promises');
const { tmpdir } = require('node:os');
const path = require('node:path');
const { loadActions, loadCommands, filterActions, actionURL } = require('./com.matwebapps.screencontrol.sdPlugin/bin/plugin.js');
const id = '1355F622-7D59-4B5F-8720-4862AC6782A6';
test('action URLs reject paths and commands in identifiers', () => {
  assert.equal(actionURL(id, id), `screencontrol://run/${id}?request=${id}`);
  for (const value of ['../test', 'x; open /tmp', '', undefined]) assert.throws(() => actionURL(value, id));
  for (const route of ['display', 'workspace', 'arrange']) assert.equal(actionURL(id, id, route), `screencontrol://${route}/${id}?request=${id}`);
  assert.throws(() => actionURL(id, id, 'quit'));
  assert.throws(() => actionURL(id, id, 'run/../../'));
});
test('direct presets coexist with legacy saved actions and preserve repeat behavior', async () => {
  const directory = await mkdtemp(path.join(tmpdir(), 'screencontrol-commands-'));
  try {
    const file = path.join(directory, 'configuration.json');
    await writeFile(file, JSON.stringify({ version: 2,
      displayLayouts: [{ id, name: 'Home' }, { id: '../bad', name: 'Invalid' }],
      workspaces: [{ id, name: 'Freelance' }],
      actions: [{ id, name: 'Toggle workspace', kind: 'open', repeatBehavior: 'toggleHide' }]
    }));
    const commands = await loadCommands(file);
    assert.deepEqual(commands.map(item => item.key), [`display:${id}`, `workspace:${id}`, `arrange:${id}`, id]);
    assert.equal(new Set(commands.map(item => item.key)).size, 4);
    assert.ok(commands.slice(0, 3).every(item => item.repeatBehavior === 'reapply'));
    assert.equal(commands.find(item => item.key === id).repeatBehavior, 'toggleHide');
    assert.equal(filterActions(commands, 'com.matwebapps.screencontrol.displays').length, 1);
    assert.equal(filterActions(commands, 'com.matwebapps.screencontrol.workspace').length, 3);
    await writeFile(file, JSON.stringify({ version: 1, actions: [] }));
    assert.deepEqual(await loadCommands(file), []);
    await writeFile(file, JSON.stringify({ version: 99, actions: [] }));
    await assert.rejects(loadCommands(file), /Unsupported/);
  } finally { await rm(directory, { recursive: true }); }
});
test('each Stream Deck category offers only matching saved actions', () => {
  const actions = [{ kind: 'displays' }, { kind: 'arrange' }, { kind: 'open' }, { kind: 'connectSidecar' }, { kind: 'disconnectSidecar' }];
  assert.equal(filterActions(actions, 'com.matwebapps.screencontrol.displays').length, 1);
  assert.equal(filterActions(actions, 'com.matwebapps.screencontrol.workspace').length, 2);
  assert.equal(filterActions(actions, 'com.matwebapps.screencontrol.sidecar').length, 2);
  assert.deepEqual(filterActions(actions, 'unknown'), []);
});
test('schema 3 offers Sidecar actions and retains existing workspace actions', async () => {
  const directory = await mkdtemp(path.join(tmpdir(), 'screencontrol-sidecar-'));
  try {
    const file = path.join(directory, 'configuration.json');
    const disconnectID = 'C45F76E4-7318-4219-A091-CA9909A3C885';
    await writeFile(file, JSON.stringify({ version: 3, actions: [
      { id, name: 'Connect', kind: 'connectSidecar', sidecar: { deviceName: 'Work iPad' } },
      { id: disconnectID, name: 'Disconnect', kind: 'disconnectSidecar', sidecar: { deviceName: 'Work iPad' } },
      { id: 'AAC90A36-EC03-463E-960B-10642C98FE24', name: 'Old workspace', kind: 'open' }
    ] }));
    const commands = await loadCommands(file);
    assert.equal((await loadActions(file)).length, 3);
    const sidecar = filterActions(commands, 'com.matwebapps.screencontrol.sidecar');
    assert.equal(sidecar.length, 2);
    assert.equal(sidecar[0].key, id);
    assert.equal(sidecar[0].route, 'run');
    assert.equal(sidecar[0].sidecar.deviceName, 'Work iPad');
    assert.equal(filterActions(commands, 'com.matwebapps.screencontrol.workspace').length, 1);
  } finally { await rm(directory, { recursive: true }); }
});
test('configuration rejects unknown versions and malformed action identifiers', async () => {
  const directory = await mkdtemp(path.join(tmpdir(), 'screencontrol-test-'));
  try {
    const file = path.join(directory, 'configuration.json');
    await writeFile(file, JSON.stringify({ version: 1, actions: [{ id, name: 'Home', kind: 'displays' }, { id: '../x', name: 'Bad', kind: 'open' }] }));
    assert.equal((await loadActions(file)).length, 1);
    await writeFile(file, JSON.stringify({ version: 2, actions: [{ id, name: 'Chrome Workspace', kind: 'open' }] }));
    assert.equal((await loadActions(file)).length, 1);
    await writeFile(file, JSON.stringify({ version: 99, actions: [] }));
    await assert.rejects(loadActions(file), /Unsupported/);
  } finally { await rm(directory, { recursive: true }); }
});
test('schema 4 Keep Awake commands stay separate from existing categories', async () => {
  const directory = await mkdtemp(path.join(tmpdir(), 'screencontrol-awake-'));
  try {
    const file = path.join(directory, 'configuration.json');
    await writeFile(file, JSON.stringify({ version: 4, actions: [
      { id, name: 'On', kind: 'enableKeepAwake', keepAwake: { keepDisplayAwake: true, durationMinutes: 60 } },
      { id: '1AAC90A3-EC03-463E-960B-10642C98FE24', name: 'Off', kind: 'disableKeepAwake' },
      { id: '2AAC90A3-EC03-463E-960B-10642C98FE24', name: 'Toggle', kind: 'toggleKeepAwake' },
      { id: '3AAC90A3-EC03-463E-960B-10642C98FE24', name: 'Workspace', kind: 'open' },
      { id: '4AAC90A3-EC03-463E-960B-10642C98FE24', name: 'Sidecar', kind: 'connectSidecar' }
    ] }));
    const commands = await loadCommands(file);
    assert.equal((await loadActions(file)).length, 5);
    assert.equal(filterActions(commands, 'com.matwebapps.screencontrol.keepawake').length, 3);
    assert.equal(filterActions(commands, 'com.matwebapps.screencontrol.workspace').length, 1);
    assert.equal(filterActions(commands, 'com.matwebapps.screencontrol.sidecar').length, 1);
    assert.equal(commands[0].route, 'run');
    assert.equal(commands[0].keepAwake.durationMinutes, 60);
  } finally { await rm(directory, { recursive: true }); }
});
