import { execFileSync, spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdirSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { createServer } from 'node:net'
import { join, resolve } from 'node:path'
import { output, screen, startDevice, launch, waitFor } from './device.mjs'
import { serve } from './server.mjs'
import { exercise, openWorkshop } from './smoke.mjs'
import config from './config.json' with { type: 'json' }

const here = import.meta.dirname
const root = resolve(here, '..')
const mode = process.argv[2]
if (!['test', 'open'].includes(mode)) throw Error('Usage: node rn/run.mjs test|open')
const test = mode === 'test'
const cleanup = []
function stop() {
  for (const close of cleanup.splice(0).reverse()) {
    try { close() } catch (error) { console.warn(error.message) }
  }
}
for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, () => {
  stop()
  process.exit(test ? 1 : 0)
})

mkdirSync(output, { recursive: true })
const temp = mkdtempSync(join(output, 'bundle-'))
cleanup.push(() => rmSync(temp, { recursive: true, force: true }))
const web = join(temp, 'web')
const exportsDir = join(output, test ? 'exports' : 'dev-exports')
let ready = false
try {
  execFileSync('python3', ['scripts/web.py', web], { stdio: 'inherit', cwd: root })
  if (test) {
    for (const path of ['report.json', 'failure.png', 'dog.png', 'cat.png', 'groom.png',
      'exports/voxelcat-orange-tabby.json', 'exports/voxelcat-orange-tabby.glb']) {
      rmSync(join(output, path), { force: true })
    }
  }
  const server = await serve(web, exportsDir, test)
  cleanup.push(() => { server.close(); server.closeAllConnections() })
  // Never launch a different Metro project already on the configured port.
  const probe = createServer().listen(config.metroPort, '127.0.0.1')
  await once(probe, 'listening')
  probe.close()
  const metro = spawn(process.execPath, ['--dns-result-order=ipv4first', 'node_modules/expo/bin/cli',
    'start', '--go', '--localhost', '--port', String(config.metroPort), '--max-workers', '2'], {
    cwd: here, stdio: 'inherit', env: {
      ...process.env, EXPO_NO_TELEMETRY: '1', EXPO_NO_DOTENV: '1', EXPO_OFFLINE: '1', CI: test ? '1' : undefined,
    },
  })
  cleanup.push(() => metro.kill())
  await waitFor('Expo on port ' + config.metroPort, async () => {
    if (metro.exitCode !== null) throw Error('Could not start Expo. Check ports and run npm run android:setup.')
    try {
      const res = await fetch('http://127.0.0.1:' + config.metroPort + '/status')
      return (await res.text()) === 'packager-status:running'
    } catch { return false }
  }, 45000)
  await startDevice(test, cleanup)
  if (metro.exitCode !== null || metro.signalCode) throw Error('Metro exited during device startup')
  ready = true
  await launch()
  if (test) await exercise(exportsDir, JSON.parse(readFileSync(join(web, 'manifest.json'))).species.cat.motions)
  else {
    await openWorkshop()
    console.log('Android workshop running. Exports at', exportsDir, 'Press Ctrl+C to stop.')
    await once(metro, 'exit')
  }
} catch (error) {
  if (ready && test) {
    try { screen('failure') } catch { /* Keep the original failure. */ }
  }
  throw error
} finally {
  stop()
}
