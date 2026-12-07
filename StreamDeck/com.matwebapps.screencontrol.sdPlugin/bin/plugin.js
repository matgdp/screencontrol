'use strict';
const fs = require('node:fs/promises');
const path = require('node:path');
const os = require('node:os');
const { execFile } = require('node:child_process');
const { randomUUID } = require('node:crypto');
const { promisify } = require('node:util');
const exec = promisify(execFile);
const root = path.join(os.homedir(), 'Library', 'Application Support', 'ScreenControl');
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const actionKinds = ['displays', 'arrange', 'open', 'connectSidecar', 'disconnectSidecar', 'enableKeepAwake', 'disableKeepAwake', 'toggleKeepAwake'];

async function loadActions(file = path.join(root, 'configuration.json')) {
  const config = JSON.parse(await fs.readFile(file, 'utf8'));
  if (![1, 2, 3, 4].includes(config.version) || !Array.isArray(config.actions)) throw new Error('Unsupported ScreenControl configuration');
  return config.actions.filter(action => action && uuidPattern.test(action.id) && typeof action.name === 'string' && actionKinds.includes(action.kind));
}
async function loadCommands(file = path.join(root, 'configuration.json')) {
  const config = JSON.parse(await fs.readFile(file, 'utf8'));
  if (![1, 2, 3, 4].includes(config.version) || !Array.isArray(config.actions)) throw new Error('Unsupported ScreenControl configuration');
  const valid = item => item && uuidPattern.test(item.id) && typeof item.name === 'string';
  const presets = (items, route, kind, group) => (items || []).filter(valid).map(item => ({
    id: item.id, key: `${route}:${item.id}`, name: item.name, route, kind, group, repeatBehavior: 'reapply'
  }));
  return [
    ...presets(config.displayLayouts, 'display', 'displays', 'Display Setups'),
    ...presets(config.workspaces, 'workspace', 'open', 'Open Workspace'),
    ...presets(config.workspaces, 'arrange', 'arrange', 'Arrange Existing Windows'),
    ...config.actions.filter(item => valid(item) && actionKinds.includes(item.kind))
      .map(item => ({ ...item, key: item.id, route: 'run', group: 'Saved Actions' }))
  ];
}
function filterActions(actions, kind) {
  const kinds = kind.endsWith('.displays') ? ['displays'] : kind.endsWith('.workspace') ? ['arrange', 'open'] : kind.endsWith('.sidecar') ? ['connectSidecar', 'disconnectSidecar'] : kind.endsWith('.keepawake') ? ['enableKeepAwake', 'disableKeepAwake', 'toggleKeepAwake'] : [];
  return actions.filter(action => kinds.includes(action.kind));
}
function actionURL(id, request, route = 'run') {
  if (!uuidPattern.test(id) || !uuidPattern.test(request) || !['run', 'display', 'workspace', 'arrange'].includes(route)) throw new Error('Invalid action identifier');
  return `screencontrol://${route}/${id}?request=${request}`;
}

function start(argv = process.argv.slice(2)) {
  const args = Object.fromEntries(Array.from({ length: Math.floor(argv.length / 2) }, (_, i) => [argv[i * 2], argv[i * 2 + 1]]));
  if (!/^\d+$/.test(args['-port'] || '') || !args['-pluginUUID'] || !args['-registerEvent']) throw new Error('Launch this plugin from Stream Deck');
  const socket = new WebSocket(`ws://127.0.0.1:${args['-port']}`);
  const settings = new Map();
  const busy = new Set();
  function send(event, context, payload) { socket.send(JSON.stringify({ event, context, ...(payload === undefined ? {} : { payload }) })); }
  socket.addEventListener('open', () => socket.send(JSON.stringify({ event: args['-registerEvent'], uuid: args['-pluginUUID'] })));
  socket.addEventListener('message', async message => {
    try {
      const data = JSON.parse(String(message.data));
      if (['willAppear', 'didReceiveSettings'].includes(data.event)) settings.set(data.context, data.payload?.settings || {});
      if (data.event === 'willDisappear') settings.delete(data.context);
      if (data.event === 'sendToPlugin' && data.payload?.command === 'listActions') {
        try {
          const actions = filterActions(await loadCommands(), data.action);
          send('sendToPropertyInspector', data.context, { actions });
        } catch { send('sendToPropertyInspector', data.context, { actions: [], error: 'Open ScreenControl and save a setup or workspace, then click Refresh.' }); }
      }
      if (data.event !== 'keyDown' || busy.has(data.context)) return;
      busy.add(data.context);
      try {
        const selected = data.payload?.settings || settings.get(data.context) || {};
        const key = selected.commandKey || selected.actionID;
        const action = filterActions(await loadCommands(), data.action).find(item => item.key === key);
        if (!action) throw new Error('Select an existing ScreenControl action');
        const request = randomUUID().toUpperCase();
        await exec('/usr/bin/open', ['-g', actionURL(action.id, request, action.route)]);
        // Acknowledgement comes from the app; opening a URL alone is not success.
        const attempts = ['connectSidecar', 'disconnectSidecar'].includes(action.kind) ? 750 : 300;
        for (let attempt = 0; attempt < attempts; attempt++) {
          await new Promise(resolve => setTimeout(resolve, 100));
          let receipt;
          const file = path.join(root, 'receipts', `${request}.json`);
          try { receipt = JSON.parse(await fs.readFile(file, 'utf8')); } catch { continue; }
          if (receipt.request !== request || receipt.action?.toUpperCase() !== action.id.toUpperCase()) continue;
          await fs.unlink(file).catch(() => {});
          send(receipt.success ? 'showOk' : 'showAlert', data.context);
          return;
        }
        throw new Error('ScreenControl did not acknowledge the action');
      } catch (error) {
        console.error(error.message);
        send('showAlert', data.context);
      } finally { busy.delete(data.context); }
    } catch (error) { console.error('Stream Deck event:', error.message); }
  });
  socket.addEventListener('error', error => console.error('Stream Deck connection:', error.message));
}

module.exports = { loadActions, loadCommands, filterActions, actionURL, start };
if (require.main === module) start();
