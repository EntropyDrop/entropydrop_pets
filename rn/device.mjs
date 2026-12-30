import { execFileSync, spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import { closeSync, existsSync, mkdirSync, openSync, readFileSync, renameSync, statfsSync, unlinkSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import config from './config.json' with { type: 'json' }

export const output = resolve(import.meta.dirname, '../build/android-test')
export const packageId = 'host.exp.exponent'
const sdk = process.env.ANDROID_HOME || process.env.ANDROID_SDK_ROOT ||
  join(homedir(), process.platform === 'darwin' ? 'Library/Android/sdk' : 'Android/Sdk')
const tools = join(sdk, 'emulator')
const adbPath = join(sdk, 'platform-tools/adb')
const avdHome = join(output, 'avd')
const avd = join(avdHome, 'PetsTest.avd')
const serial = 'emulator-5570'
const version = '55.0.7'
const apk = 'Expo-Go-' + version + '.apk'
const digest = '6368eec8973ebb011c6f4f9d32afebe3fc64dd3125f2c0b529767e88dccf64ab'

export async function waitFor(name, check, timeout = 20000) {
  const end = Date.now() + timeout
  do {
    const value = await check()
    if (value) return value
    await delay(350)
  } while (Date.now() < end)
  throw Error('Timed out waiting for ' + name)
}

export function adb(...args) {
  return execFileSync(adbPath, ['-s', serial, ...args], {
    encoding: 'utf8', timeout: 120000, maxBuffer: 8 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'],
  }).trim()
}

export function screen(name) {
  const data = execFileSync(adbPath, ['-s', serial, 'exec-out', 'screencap', '-p'],
    { timeout: 15000, maxBuffer: 12 * 1024 * 1024 })
  writeFileSync(join(output, name + '.png'), data)
  return data
}

function configure(gpu, softwareTest) {
  const abi = process.arch === 'arm64' ? 'arm64-v8a' : 'x86_64'
  const tag = ['google_apis', 'google_apis_playstore'].find(t =>
    existsSync(join(sdk, 'system-images/android-36', t, abi, 'system.img')))
  if (!existsSync(adbPath) || !existsSync(join(tools, 'emulator')) || !tag) {
    throw Error('Install Android Emulator, platform-tools and an API 36 Google APIs image for ' + abi + ' in ' + sdk)
  }
  mkdirSync(avd, { recursive: true })
  writeFileSync(join(avdHome, 'PetsTest.ini'), 'avd.ini.encoding=UTF-8\npath=' + avd + '\ntarget=android-36\n')
  if (existsSync(join(avd, 'config.ini'))) return
  // Keep the same dp viewport while cutting software-rendered pixels by 75%.
  const scale = softwareTest ? 1 : 2
  const settings = {
    AvdId: 'PetsTest', 'abi.type': abi, 'PlayStore.enabled': tag.endsWith('playstore'),
    'avd.ini.displayname': 'PetsTest', 'disk.dataPartition.size': '6G',
    'hw.cpu.arch': abi === 'arm64-v8a' ? 'arm64' : abi, 'hw.cpu.ncore': softwareTest ? 2 : 4,
    'hw.gpu.enabled': 'yes', 'hw.gpu.mode': gpu, 'hw.keyboard': 'yes',
    'hw.lcd.width': 412 * scale, 'hw.lcd.height': softwareTest ? 916 : 1830, 'hw.lcd.density': 160 * scale,
    'hw.mainKeys': 'no', 'hw.ramSize': 2048, 'hw.sdCard': 'no',
    'hw.audioInput': 'no', 'hw.camera.back': 'none', 'hw.camera.front': 'none',
    'image.sysdir.1': 'system-images/android-36/' + tag + '/' + abi + '/',
    'tag.id': tag, 'tag.display': tag === 'google_apis' ? 'Google APIs' : 'Google Play',
    target: 'android-36', 'vm.heapSize': 256, showDeviceFrame: 'no',
  }
  writeFileSync(join(avd, 'config.ini'), Object.entries(settings).map(([k, v]) => k + '=' + v + '\n').join(''))
}

function prepareDisk() {
  // Play images default to 6 GiB. On small APFS volumes format an empty sparse
  // ext4 base with the SDK tools, leaving the writable overlay to the emulator.
  const disk = join(avd, 'userdata-qemu.img')
  if (process.platform !== 'darwin') return
  if (existsSync(disk)) return existsSync(join(avd, 'temporary-data'))
  const { bavail, bsize } = statfsSync(avd)
  if (bavail * bsize >= 8 * 1024 ** 3) return
  if (bavail * bsize < 3 * 1024 ** 3) throw Error('Free at least 3 GiB for the first AVD boot')
  const raw = join(avd, 'initial.ext4')
  execFileSync(join(tools, 'bin64/mkfs.ext4'), ['-q', '-F', '-b', '4096', '-L', 'data', '-m', '0',
    '-E', 'lazy_itable_init=1,lazy_journal_init=1', raw, '1572864'])
  execFileSync(join(tools, 'qemu-img'), ['convert', '-f', 'raw', '-O', 'qcow2', raw, disk + '.tmp'])
  renameSync(disk + '.tmp', disk)
  unlinkSync(raw)
  writeFileSync(join(avd, 'temporary-data'), '')
  return true
}

function install() {
  if (adb('shell', 'dumpsys', 'package', packageId).includes('versionName=' + version + '\n')) return
  const path = join(output, apk)
  if (!existsSync(path)) {
    const url = 'https://github.com/expo/expo-go-releases/releases/download/Expo-Go-' + version + '/' + apk
    execFileSync('curl', ['-fsSL', '--retry', '3', '-o', path + '.part', url], { stdio: 'inherit' })
    renameSync(path + '.part', path)
  }
  if (createHash('sha256').update(readFileSync(path)).digest('hex') !== digest) {
    throw Error('Expo Go SHA-256 mismatch. Remove the invalid download at ' + path)
  }
  console.log('Installing verified', apk)
  console.log(adb('install', '-r', path))
}

export async function startDevice(test, cleanup) {
  const gpu = process.env.PET_ANDROID_GPU || (process.platform === 'darwin' ? 'host' : 'swiftshader')
  const softwareTest = test && ['swiftshader', 'lavapipe'].includes(gpu)
  configure(gpu, softwareTest)
  execFileSync(adbPath, ['start-server'])
  const present = () => execFileSync(adbPath, ['devices'], { encoding: 'utf8' }).includes(serial + '\t')
  if (!present()) {
    const temporary = prepareDisk()
    if (temporary) console.log('Low disk space. Using a temporary Android data partition.')
    console.log('Booting PetsTest with', gpu)
    const log = openSync(join(output, 'emulator.log'), 'w')
    const emulator = spawn(join(tools, 'emulator'), [
      '-avd', 'PetsTest', '-port', '5570', '-no-snapshot', '-no-boot-anim', '-no-audio', '-no-metrics',
      // Use GLES for the system WebView on software-only runners.
      '-gpu', gpu, ...(softwareTest ? ['-feature', '-Vulkan'] : []),
      ...(test ? ['-no-window'] : []), ...(temporary ? ['-read-only'] : []),
    ], {
      env: { ...process.env, ANDROID_HOME: sdk, ANDROID_AVD_HOME: avdHome },
      stdio: ['ignore', log, log],
    })
    closeSync(log)
    let stopping = false
    emulator.on('exit', (code, signal) => {
      if (!stopping) console.error('Emulator exited during the run', signal || code)
    })
    cleanup.push(() => { stopping = true; emulator.kill() })
    await waitFor('Android boot', () => {
      if (emulator.exitCode !== null || emulator.signalCode) throw Error('AVD failed. See ' + output + '/emulator.log')
      if (!present()) return false
      try { return adb('shell', 'getprop', 'sys.boot_completed') === '1' } catch { return false }
    }, 240000)
  }
  if (adb('emu', 'avd', 'path').split(/\r?\n/)[0] !== avd) {
    throw Error(serial + ' belongs to another AVD. Free port 5570 before continuing.')
  }
  console.log(serial, 'Android', adb('shell', 'getprop', 'ro.build.version.release'),
    adb('shell', 'dumpsys', 'webviewupdate').split('\n')[1]?.trim())
  install()
  for (const port of [config.metroPort, new URL(config.workshop).port]) {
    const tcp = 'tcp:' + port
    adb('reverse', tcp, tcp)
    cleanup.push(() => adb('reverse', '--remove', tcp))
  }
  adb('shell', 'input', 'keyevent', 'KEYCODE_WAKEUP')
  adb('shell', 'wm', 'dismiss-keyguard')
}

export async function launch() {
  adb('shell', 'am', 'force-stop', packageId)
  // Let Android finish removing the previous task. Otherwise the transient
  // Expo launcher can close before handing the link to ExperienceActivity.
  await delay(850)
  const open = () => adb('shell', 'am', 'start', '-W', '-a', 'android.intent.action.VIEW',
    '-d', 'exp://127.0.0.1:' + config.metroPort, '-p', packageId)
  let result = open()
  if (!result.includes('ExperienceActivity')) {
    await delay(1500)
    if (!adb('shell', 'dumpsys', 'window', 'windows').split('\n').some(line =>
      line.includes('mCurrentFocus') && line.includes(packageId))) result = open()
  }
  if (!result.includes('Status: ok')) throw Error(result)
}
