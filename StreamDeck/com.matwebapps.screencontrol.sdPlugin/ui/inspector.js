'use strict';
let socket, context, action, settings = {}, actions = [];
const select = document.getElementById('actions');
const labels = { reapply: 'Reapply layout', toggleHide: 'Show / minimize windows', toggleClose: 'Open / close windows', toggleQuit: 'Open / quit apps' };
function send(event, payload) { socket.send(JSON.stringify({ event, context, action, payload })); }
function refresh() { send('sendToPlugin', { command: 'listActions' }); }
function showBehavior() { document.getElementById('behavior').textContent = labels[actions.find(item => item.id === select.value)?.repeatBehavior] || ''; }
window.connectElgatoStreamDeckSocket = (port, uuid, registerEvent, info, actionInfo) => {
  context = uuid;
  const details = JSON.parse(actionInfo);
  action = details.action; settings = details.payload.settings || {};
  socket = new WebSocket(`ws://127.0.0.1:${port}`);
  socket.onopen = () => { socket.send(JSON.stringify({ event: registerEvent, uuid })); refresh(); };
  socket.onmessage = message => {
    const data = JSON.parse(message.data);
    if (data.event !== 'sendToPropertyInspector') return;
    actions = data.payload.actions || [];
    select.replaceChildren(new Option('Choose an action…', ''));
    for (const item of actions) select.add(new Option(item.name, item.id));
    select.value = settings.actionID || '';
    document.getElementById('error').textContent = data.payload.error || (settings.actionID && !actions.some(item => item.id === settings.actionID) ? 'The selected action was deleted. Choose another.' : '');
    showBehavior();
  };
};
select.onchange = () => { settings.actionID = select.value; send('setSettings', settings); showBehavior(); };
document.getElementById('refresh').onclick = refresh;
