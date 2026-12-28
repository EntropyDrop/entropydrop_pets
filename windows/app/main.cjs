const { app, BrowserWindow, dialog, ipcMain, Menu, protocol, screen, session, Tray } = require('electron')
const fs = require('node:fs')
const path = require('node:path')
const { parseExport, parseSave, hit } = require('./protocol.cjs')

const productName = app.getName()
const base = 'voxelpup://app/'
const web = path.join(__dirname, 'web')
const manifest = JSON.parse(fs.readFileSync(path.join(web, 'manifest.json'), 'utf8'))
const icon = path.join(__dirname, 'Paw.png')
const smoke = process.argv.includes('--smoke-test')
if (smoke) {
    app.setPath('userData', fs.mkdtempSync(path.join(app.getPath('temp'), 'entropydrop-pets-smoke-')))
    app.commandLine.appendSwitch('enable-unsafe-swiftshader')
    setTimeout(() => app.exit(2), 60000)
} else {
    // Electron derives userData from productName. Keep existing pets and workshop storage together.
    const legacy = path.join(app.getPath('appData'), 'Voxel Pet')
    if (!fs.existsSync(path.join(app.getPath('userData'), 'pets.json')) && fs.existsSync(path.join(legacy, 'pets.json'))) {
        app.setPath('userData', legacy)
    }
}
protocol.registerSchemesAsPrivileged([{ scheme: 'voxelpup', privileges: { standard: true, secure: true, supportFetchAPI: true } }])
const file = path.join(app.getPath('userData'), 'pets.json')
let state = { dog: '', cat: '', species: 'dog' }
let pet, editor, tray, drag, mask
let epoch = 0, ignore = true, closing = false, walking = false, direction = 1

function restore() {
    if (!fs.existsSync(file)) return
    const data = JSON.parse(fs.readFileSync(file, 'utf8'))
    for (const species of ['dog', 'cat']) {
        if (data[species]) parseSave({ species, json: data[species] }, manifest.species)
    }
    state = { dog: data.dog || '', cat: data.cat || '', species: data.species === 'cat' ? 'cat' : 'dog' }
}
function send(data) {
    if (pet && !pet.isDestroyed()) pet.webContents.send('pet', data)
}
function refresh() {
    const species = state.species
    send({ type: 'pet', species, json: state[species] || JSON.stringify({ preset: manifest.species[species].presets[0].id }) })
}
function authorized(event, win, page) {
    return win && !win.isDestroyed() && event.sender === win.webContents &&
        event.senderFrame === win.webContents.mainFrame && event.senderFrame.url === base + page
}
function openWorkshop() {
    editor.show()
    editor.focus()
}
function menu() {
    return Menu.buildFromTemplate([
        { label: productName + ' · Workshop', click: openWorkshop },
        { label: 'Walk', type: 'checkbox', checked: walking, click: () => {
            walking = !walking
            send({ type: 'motion', motion: walking ? 'walk' : 'idle' })
        } },
        { label: 'Play', submenu: manifest.species[state.species].motions.map(motion => ({
            label: motion[0].toUpperCase() + motion.slice(1),
            click() { walking = false; send({ type: 'motion', motion }) },
        })) },
        { label: pet.isVisible() ? 'Hide pet' : 'Show pet', click: () => pet.isVisible() ? pet.hide() : pet.showInactive() },
        { label: 'Always on top', type: 'checkbox', checked: pet.isAlwaysOnTop(), click: () => pet.setAlwaysOnTop(!pet.isAlwaysOnTop()) },
        { type: 'separator' },
        { label: 'Quit', click: () => app.quit() },
    ])
}
function checkSmoke() {
    if (smoke && epoch > 0 && mask?.length === 1152) app.exit(0)
}

ipcMain.handle('workshop', async (event, message) => {
    if (!authorized(event, editor, 'editor.html') || message?.version !== 1) throw Error('Invalid sender')
    if (message.type === 'ready') {
        epoch++
        setImmediate(checkSmoke)
        return { version: 1, epoch, ...state }
    }
    if (!epoch || message.epoch !== epoch) return 'stale'
    if (message.type === 'save') {
        const { species, json } = parseSave(message, manifest.species)
        const next = { ...state, species, [species]: json }
        fs.writeFileSync(file + '.tmp', JSON.stringify(next))
        fs.renameSync(file + '.tmp', file)
        if (species !== state.species) send({ type: 'motion', motion: walking ? 'walk' : 'idle' })
        state = next
        refresh()
        return 'saved'
    }
    if (message.type !== 'exportFile') throw Error('Unknown request')
    const data = parseExport(message, manifest.species)
    const ext = path.extname(message.filename).slice(1)
    const result = await dialog.showSaveDialog(editor, {
        defaultPath: message.filename, filters: [{ name: ext.toUpperCase(), extensions: [ext] }],
    })
    if (result.canceled) return 'cancelled'
    if (path.extname(result.filePath).toLowerCase() !== '.' + ext) throw Error('Unexpected extension')
    await fs.promises.writeFile(result.filePath, data)
    return 'saved'
})
ipcMain.on('projection', (event, data) => {
    if (!authorized(event, pet, 'pet.html')) return
    if (data.type === 'petReady') refresh()
    if (data.type === 'petProjection' && data.size === 96 && typeof data.mask === 'string' && data.mask.length === 1536) {
        mask = Buffer.from(data.mask, 'base64')
        checkSmoke()
    }
})
ipcMain.on('gesture', (event, kind) => {
    if (!authorized(event, pet, 'pet.html')) return
    if (kind === 'start') drag = { start: screen.getCursorScreenPoint(), origin: pet.getBounds(), moved: false }
    if (kind === 'end') {
        if (drag && !drag.moved) send({ type: 'tap' })
        drag = null
    }
    if (kind === 'open') openWorkshop()
    if (kind === 'menu') menu().popup()
})

function step() {
    if (pet.isDestroyed() || !pet.isVisible()) return
    const point = screen.getCursorScreenPoint()
    const bounds = pet.getBounds()
    if (drag) {
        const dx = point.x - drag.start.x, dy = point.y - drag.start.y
        if (Math.hypot(dx, dy) > 4) drag.moved = true
        if (drag.moved) pet.setPosition(drag.origin.x + dx, drag.origin.y + dy)
        return
    }
    if (walking) {
        const area = screen.getDisplayMatching(bounds).workArea
        const left = area.x, right = area.x + area.width - bounds.width
        if (bounds.x <= left || bounds.x >= right) {
            direction = bounds.x <= left ? 1 : -1
            send({ type: 'face', direction: direction === 1 ? 'right' : 'left' })
        }
        bounds.x += direction * 2
        pet.setPosition(bounds.x, bounds.y)
    }
    const next = !hit(mask, bounds, point)
    if (next !== ignore) { ignore = next; pet.setIgnoreMouseEvents(ignore) }
}

function create(page, options) {
    const win = new BrowserWindow({
        title: productName, icon, ...options,
        webPreferences: { preload: path.join(__dirname, 'preload.cjs'), sandbox: true, nodeIntegration: false, contextIsolation: true },
    })
    // The pinned workshop has its own HTML title. Keep the native app name on reload too.
    win.on('page-title-updated', event => event.preventDefault())
    win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
    win.webContents.on('will-navigate', event => event.preventDefault())
    win.webContents.on('will-attach-webview', event => event.preventDefault())
    win.webContents.on('render-process-gone', () => { if (!closing) win.reload() })
    win.removeMenu()
    win.loadURL(base + page).catch(error => { console.error(error); app.exit(1) })
    return win
}

if (!app.requestSingleInstanceLock()) app.quit()
else {
    app.on('second-instance', () => { if (editor) openWorkshop() })
    app.on('before-quit', () => { closing = true })
    app.whenReady().then(() => {
        protocol.handle('voxelpup', async request => {
            const url = new URL(request.url)
            const name = url.pathname.slice(1)
            if (url.host !== 'app' || !Object.hasOwn(manifest.files, name)) return new Response('Not found', { status: 404 })
            const mime = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png' }
            return new Response(await fs.promises.readFile(path.join(web, name)), {
                headers: { 'Content-Type': mime[path.extname(name)] || 'application/octet-stream' },
            })
        })
        session.defaultSession.setPermissionRequestHandler((_contents, _permission, callback) => callback(false))
        session.defaultSession.setPermissionCheckHandler(() => false)
        try { restore() } catch {
            fs.renameSync(file, file + '.' + Date.now() + '.bak')
        }
        const area = screen.getPrimaryDisplay().workArea
        pet = create('pet.html', {
            x: area.x + area.width - 280, y: area.y + area.height - 235,
            width: 220, height: 220, frame: false, transparent: true, resizable: false,
            hasShadow: false, alwaysOnTop: true, skipTaskbar: true, focusable: false, show: !smoke,
        })
        pet.setIgnoreMouseEvents(true)
        editor = create('editor.html', { width: 1200, height: 820, minWidth: 400, minHeight: 480, show: !smoke, backgroundColor: '#0d0d0f' })
        editor.on('close', event => {
            if (!closing) { event.preventDefault(); editor.hide() }
        })
        if (!smoke) {
            tray = new Tray(icon)
            tray.setToolTip(productName)
            tray.on('click', openWorkshop)
            tray.on('right-click', () => tray.popUpContextMenu(menu()))
            setInterval(step, 32)
        }
    }).catch(error => { console.error(error); app.exit(1) })
}
