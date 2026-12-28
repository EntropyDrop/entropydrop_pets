const { contextBridge, ipcRenderer } = require('electron')

if (location.href === 'voxelpup://app/editor.html') {
    contextBridge.exposeInMainWorld('voxelPetNative', {
        invoke: message => ipcRenderer.invoke('workshop', message),
        receive: listener => ipcRenderer.on('selection', (_, data) => listener(data)),
    })
} else if (location.href === 'voxelpup://app/pet.html') {
    contextBridge.exposeInMainWorld('voxelPetDesktop', {
        postMessage: data => ipcRenderer.send('projection', data),
        subscribe: listener => ipcRenderer.on('pet', (_, data) => listener(data)),
    })
    window.addEventListener('pointerdown', event => {
        if (event.button !== 0) return
        event.target.setPointerCapture(event.pointerId)
        ipcRenderer.send('gesture', 'start')
    })
    window.addEventListener('pointerup', event => { if (event.button === 0) ipcRenderer.send('gesture', 'end') })
    window.addEventListener('pointercancel', () => ipcRenderer.send('gesture', 'end'))
    window.addEventListener('dblclick', () => ipcRenderer.send('gesture', 'open'))
    window.addEventListener('contextmenu', event => {
        event.preventDefault()
        ipcRenderer.send('gesture', 'menu')
    })
}
