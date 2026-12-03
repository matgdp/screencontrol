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

async function loadActions(file = path.join(root, 'configuration.json')) {
  const config = JSON.parse(await fs.readFile(file, 'utf8'));
  if (![1, 2].includes(config.version) || !Array.isArray(config.actions)) throw new Error('Unsupported ScreenControl configuration');
  return config.actions.filter(action => uuidPattern.test(action.id) && typeof action.name === 'string' && ['displays', 'arrange', 'open'].includes(action.kind));
}
function filterActions(actions, kind) {
  return actions.filter(action => kind.endsWith('.displays') ? action.kind === 'displays' : action.kind !== 'displays');
}
function actionURL(id, request) {
  if (!uuidPattern.test(id) || !uuidPattern.test(request)) throw new Error('Invalid action identifier');
  return `screencontrol://run/${id}?request=${request}`;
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
          const actions = filterActions(await loadActions(), data.action).map(({ id, name, repeatBehavior }) => ({ id, name, repeatBehavior }));
          send('sendToPropertyInspector', data.context, { actions });
        } catch { send('sendToPropertyInspector', data.context, { actions: [], error: 'Open ScreenControl and save an action first, then click Refresh.' }); }
      }
      if (data.event !== 'keyDown' || busy.has(data.context)) return;
      busy.add(data.context);
      try {
        const id = data.payload?.settings?.actionID || settings.get(data.context)?.actionID;
        const action = filterActions(await loadActions(), data.action).find(item => item.id === id);
        if (!action) throw new Error('Select an existing ScreenControl action');
        const request = randomUUID().toUpperCase();
        await exec('/usr/bin/open', ['-g', actionURL(action.id, request)]);
        // Acknowledgement comes from the app; opening a URL alone is not success.
        for (let attempt = 0; attempt < 300; attempt++) {
          await new Promise(resolve => setTimeout(resolve, 100));
          let receipt;
          const file = path.join(root, 'receipts', `${request}.json`);
          try { receipt = JSON.parse(await fs.readFile(file, 'utf8')); } catch { continue; }
          if (receipt.request !== request || receipt.action !== action.id) continue;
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

module.exports = { loadActions, filterActions, actionURL, start };
if (require.main === module) start();
