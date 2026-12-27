// Stream Deck plugin protocol. Uses the WebSocket provided by Node 22.
const args = process.argv.slice(2)
const option = name => args[args.indexOf(name) + 1]
const ws = new WebSocket('ws://127.0.0.1:' + option('-port'))
const send = message => ws.send(JSON.stringify(message))
ws.onopen = () => send({event: option('-registerEvent'), uuid: option('-pluginUUID')})
ws.onclose = () => process.exit(0)
ws.onerror = () => process.exit(1)
const counts = new Map()
ws.onmessage = ({data}) => {
  const {event, context, payload} = JSON.parse(data)
  if (event === 'willAppear') {
    counts.set(context, Number(payload.settings.count) || 0)
  } else if (event === 'keyDown') {
    const count = (counts.get(context) || 0) + 1
    counts.set(context, count)
    send({event: 'setSettings', context, payload: {count}})
  } else return
  send({event: 'setTitle', context, payload: {title: 'Count ' + counts.get(context), target: 0}})
}
