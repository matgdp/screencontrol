const { test } = require('node:test');
const assert = require('node:assert/strict');
const { mkdtemp, writeFile, rm } = require('node:fs/promises');
const { tmpdir } = require('node:os');
const path = require('node:path');
const { loadActions, filterActions, actionURL } = require('./com.matwebapps.screencontrol.sdPlugin/bin/plugin.js');
const id = '1355F622-7D59-4B5F-8720-4862AC6782A6';
test('action URLs reject paths and commands in identifiers', () => {
  assert.equal(actionURL(id, id), `screencontrol://run/${id}?request=${id}`);
  for (const value of ['../test', 'x; open /tmp', '', undefined]) assert.throws(() => actionURL(value, id));
});
test('each Stream Deck category offers only matching saved actions', () => {
  const actions = [{ kind: 'displays' }, { kind: 'arrange' }, { kind: 'open' }];
  assert.equal(filterActions(actions, 'com.matwebapps.screencontrol.displays').length, 1);
  assert.equal(filterActions(actions, 'com.matwebapps.screencontrol.workspace').length, 2);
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
