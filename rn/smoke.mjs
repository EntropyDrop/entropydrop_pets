import assert from 'node:assert/strict'
import { once } from 'node:events'
import { writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { PNG } from 'pngjs'
import { adb, launch, output, packageId, screen, waitFor } from './device.mjs'
import { verifyExports } from './verify-exports.mjs'
import config from './config.json' with { type: 'json' }

const editor = config.workshop + '/editor.html?platform=android'
const input = (...args) => adb('shell', 'input', ...args.map(String))
const tap = (x, y) => input('tap', Math.round(x), Math.round(y))

// The Expo Go onboarding sheet and floating tools shortcut intercept native taps.
async function dismissTools() {
  for (let attempt = 0; attempt < 5; ++attempt) {
    adb('shell', 'uiautomator', 'dump', '/sdcard/pets.xml')
    const xml = adb('shell', 'cat', '/sdcard/pets.xml')
    const find = key => {
      const node = xml.split('<node ').find(n => n.includes('package="' + packageId + '"') && n.includes(key))
      return node?.match(/bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"/)?.slice(1).map(Number)
    }
    const close = find('content-desc="Close"')
    const tools = find('content-desc="Tools"')
    const toggle = find('text="Tools button"')
    const intro = xml.includes('This is the developer menu') && find('text="Continue"')
    if (toggle && close) {
      // The native switch is in the same row as its label.
      tap(close[0] - 32, (toggle[1] + toggle[3]) / 2)
      await delay(400)
      tap((close[0] + close[2]) / 2, (close[1] + close[3]) / 2)
    } else if (intro || tools) {
      const [x, y, right, bottom] = intro || tools
      tap((x + right) / 2, (y + bottom) / 2)
    } else return
    await delay(700)
  }
  throw Error('Expo Go tools still cover the editor')
}

async function inspect(action) {
  const pid = await waitFor('Expo Go WebView', () => {
    let pid
    try { pid = adb('shell', 'pidof', packageId) }
    catch (error) {
      if (error.status === 1) return false
      throw error
    }
    return pid && adb('shell', 'cat', '/proc/net/unix').includes('@webview_devtools_remote_' + pid) && pid
  }, 120000)
  const port = adb('forward', 'tcp:0', 'localabstract:webview_devtools_remote_' + pid)
  let socket
  try {
    const currentTab = async () => {
      const response = await fetch('http://127.0.0.1:' + port + '/json/list', { signal: AbortSignal.timeout(15000) })
      return (await response.json()).find(t => t.url === editor)
    }
    const tab = await waitFor(editor, currentTab)
    console.log('Connecting to Android WebView in process', pid)
    socket = new WebSocket(tab.webSocketDebuggerUrl)
    await once(socket, 'open', { signal: AbortSignal.timeout(20000) })
    let id = 0
    async function evaluate(expression) {
      const signal = AbortSignal.timeout(45000)
      socket.send(JSON.stringify({ id: ++id, method: 'Runtime.evaluate',
        params: { expression, awaitPromise: true, returnByValue: true } }))
      while (true) {
        const [event] = await once(socket, 'message', { signal })
        const reply = JSON.parse(event.data)
        if (reply.id !== id) continue
        if (reply.error || reply.result.exceptionDetails) throw Error(JSON.stringify(reply))
        return reply.result.result.value
      }
    }
    const wait = expression => waitFor(expression, () => evaluate(expression), 45000)
    const query = selector => 'document.querySelector(' + JSON.stringify(selector) + ')'
    // Read CSS geometry over CDP. Send the touch through Android's input system.
    const rect = async selector => {
      const box = await evaluate('(' + (element => {
        const { x, y, width, height } = element.getBoundingClientRect()
        const hit = element.contains(document.elementFromPoint(x + width / 2, y + height / 2))
        return { x, y, width, height, hit, scale: devicePixelRatio }
      }) + ')(' + query(selector) + ')')
      // Safe area insets can change after the WebView publishes the target.
      const view = JSON.parse((await currentTab()).description)
      return {
        x: view.screenX + box.x * box.scale, y: view.screenY + box.y * box.scale,
        width: box.width * box.scale, height: box.height * box.scale, hit: box.hit,
      }
    }
    const press = async (selector, offset = 0.5) => {
      await wait(query(selector) + ' != null')
      if (!(await rect(selector)).hit) {
        await evaluate(query(selector) + '.scrollIntoView({block:"center",inline:"center",behavior:"instant"})')
        await delay(400)
      }
      const box = await rect(selector)
      assert.ok(box.hit, 'Unreachable control ' + selector)
      await evaluate('window.tapReceived = false; ' + query(selector) +
        '.addEventListener("click", () => { window.tapReceived = true }, {once:true, capture:true})')
      const x = Math.round(box.x + box.width * offset)
      const y = Math.round(box.y + box.height / 2)
      console.log('Android tap', selector, x, y)
      tap(x, y)
      await waitFor('Android tap on ' + selector, () => evaluate('window.tapReceived'), 15000)
    }
    await wait('!!window.ReactNativeWebView && !!window.voxelPetReply && !!document.querySelector(".pet-workshop")')
    if (!action) {
      await wait(webgl)
      await dismissTools()
      return
    }
    // Observe the real v1 round-trip without replacing the native result.
    await evaluate(`(() => {
      const send = window.VoxelPetAndroid.postMessage
      const reply = window.voxelPetReply
      const pending = new Map()
      window.receipts = {}
      window.VoxelPetAndroid.postMessage = text => {
        const { id, type, filename, json } = JSON.parse(text)
        if (type === 'save' || type === 'exportFile') pending.set(id, filename || JSON.parse(json).head)
        send(text)
      }
      window.voxelPetReply = (id, result, error) => {
        reply(id, result, error)
        if (pending.has(id)) window.receipts[pending.get(id)] = error || result
        pending.delete(id)
      }
    })()`)
    const saved = async key => {
      const result = await waitFor('Android save reply for ' + key,
        () => evaluate('window.receipts[' + JSON.stringify(key) + ']'), 45000)
      assert.equal(result, 'saved', key)
    }
    try { return await action({ pid, wait, press, rect, saved }) }
    catch (error) {
      if (error.name !== 'AbortError' && socket.readyState === WebSocket.OPEN) {
        console.error('WebView receipts:', await evaluate('window.receipts').catch(() => null))
      }
      throw error
    }
  } finally {
    socket?.close()
    // ADB drops the forwarding rule if the device disappears. Keep the original error.
    try { adb('forward', '--remove', 'tcp:' + port) }
    catch (error) { console.warn(error.message) }
  }
}

const canvas = '.pet-workshop canvas'
const cat = '.pet-species a[href="/pet/cat"]'
const wide = 'input[name$="-head"][value="wide"]'
const groom = '.pet-motion-strip button[value="groom"]'
const active = selector => '!!document.querySelector(' + JSON.stringify(selector + '[aria-current="page"]') + ')'
const webgl = `(() => {
  const canvas = document.querySelector('.pet-workshop canvas')
  const gl = canvas?.getContext('webgl2')
  return canvas?.tabIndex === 0 && canvas.clientWidth > 0 && !!gl && !gl.isContextLost()
})()`

function changedPixels(first, second, rect) {
  const a = PNG.sync.read(first)
  const b = PNG.sync.read(second)
  assert.equal(a.width, b.width)
  assert.equal(a.height, b.height)
  let changed = 0
  // Only sample the pet in the central canvas, excluding the clock and controls.
  for (let y = Math.round(rect.y + rect.height * 0.22); y < rect.y + rect.height * 0.8; y++) {
    for (let x = Math.round(rect.x + rect.width * 0.2); x < rect.x + rect.width * 0.8; x++) {
      const index = (a.width * y + x) * 4
      if (Math.abs(a.data[index] - b.data[index]) > 12) changed++
    }
  }
  return changed
}

export const openWorkshop = () => inspect()

export async function exercise(directory, motions) {
  const first = await inspect(async ({ pid, wait, press, saved }) => {
    await wait(active('.pet-species a[href="/pet/dog"]'))
    await wait(webgl)
    await dismissTools()
    screen('dog')
    console.log('PASS Android WebView, dog, WebGL2')
    await press(cat)
    await wait(active(cat))
    await press(wide + ' + label')
    await saved('wide')
    console.log('PASS cat, wide head, Android save')
    return pid
  })
  await launch()
  const report = await inspect(async ({ pid, wait, press, rect, saved }) => {
    assert.notEqual(first, pid)
    await wait(active(cat))
    await wait('document.querySelector(\'' + wide + '\')?.checked')
    await wait(webgl)
    console.log('PASS restored cat and wide head after force-stop', first, '->', pid)
    await press(groom)
    await wait('!!document.querySelector(\'' + groom + '[aria-pressed="true"]\')')
    await delay(350)
    const bounds = await rect(canvas)
    const frame = screen('cat')
    let changed = 0
    for (let i = 0; changed < 100 && i < 4; i++) {
      await delay(420)
      changed = changedPixels(frame, screen('groom'), bounds)
    }
    assert.ok(changed >= 100, 'Groom did not change the rendered pet')
    console.log('PASS Groom animation, changed pixels:', changed)
    for (const [selector, extension] of [['.pet-files button:last-child', 'json'], ['.pet-header .pet-primary', 'glb']]) {
      // Tap the download icon, clear of Expo's top-right floating tools area.
      await press(selector, extension === 'glb' ? 0.22 : 0.5)
      await saved('voxelcat-orange-tabby.' + extension)
      if (extension === 'json') await wait('!document.querySelector(\'[role="status"]\')?.textContent')
    }
    return { ...verifyExports(directory, motions), changedPixels: changed, pids: [first, pid] }
  })
  writeFileSync(join(output, 'report.json'), JSON.stringify(report, null, 2) + '\n')
  console.log('PASS JSON and GLB read back from Android', report)
}
