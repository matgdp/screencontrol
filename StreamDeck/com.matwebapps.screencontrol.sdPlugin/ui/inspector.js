'use strict';
let socket, context, action, settings = {}, actions = [];
const select = document.getElementById('actions');
const labels = { reapply: 'Reapply layout', toggleHide: 'Show / minimize windows', toggleClose: 'Open / close windows', toggleQuit: 'Open / quit apps' };
function send(event, payload) { socket.send(JSON.stringify({ event, context, action, payload })); }
function refresh() { send('sendToPlugin', { command: 'listActions' }); }
function showBehavior() {
  const item = actions.find(item => item.key === select.value);
  if (['enableKeepAwake', 'disableKeepAwake', 'toggleKeepAwake'].includes(item?.kind)) {
    const options = item.keepAwake || { keepDisplayAwake: true, durationMinutes: 0 };
    const mode = options.keepDisplayAwake ? 'Mac + display with automatic screensaver prevention' : 'Mac only';
    const duration = options.durationMinutes ? `${options.durationMinutes} minutes` : 'until stopped';
    document.getElementById('behavior').textContent = item.kind === 'disableKeepAwake'
      ? 'Stops ScreenControl’s current Keep Awake session.'
      : `${item.kind === 'toggleKeepAwake' ? 'Toggles on/off' : 'Starts or restarts'}: ${mode}, ${duration}. Ends when ScreenControl quits.`;
    return;
  }
  document.getElementById('behavior').textContent = item?.sidecar
    ? `${item.kind === 'connectSidecar' ? 'Connect' : 'Disconnect'} ${item.sidecar.deviceName}. Repeating keeps that state.${item.sidecar.layoutID ? ' Then start a 15-second display trial; choose Keep in the menu bar.' : ''}`
    : labels[item?.repeatBehavior] || '';
}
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
    select.replaceChildren(new Option('Choose a setup or action…', ''));
    const groups = new Map();
    for (const item of actions) {
      if (!groups.has(item.group)) {
        const group = document.createElement('optgroup'); group.label = item.group;
        groups.set(item.group, group); select.append(group);
      }
      groups.get(item.group).append(new Option(item.name, item.key));
    }
    const selected = settings.commandKey || settings.actionID || '';
    select.value = selected;
    document.getElementById('error').textContent = data.payload.error || (selected && !actions.some(item => item.key === selected) ? 'The selected setup or action was deleted. Choose another.' : '');
    showBehavior();
  };
};
select.onchange = () => { settings.commandKey = select.value; delete settings.actionID; send('setSettings', settings); showBehavior(); };
document.getElementById('refresh').onclick = refresh;
