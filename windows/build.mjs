import { packager } from '@electron/packager'
import { mkdirSync, mkdtempSync, rmSync, readFileSync, cpSync, writeFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { resolve } from 'node:path'

const { devDependencies, productName, version, license } = JSON.parse(readFileSync('package.json'))
mkdirSync('build', { recursive: true })
const stage = mkdtempSync(resolve('build', 'stage-'))
try {
    cpSync('app', stage, { recursive: true })
    cpSync('../assets/Paw.png', stage + '/Paw.png')
    execFileSync(process.platform === 'win32' ? 'python' : 'python3',
        ['../scripts/web.py', stage + '/web'], { stdio: 'inherit' })
    writeFileSync(stage + '/package.json', JSON.stringify({ name: 'entropydrop-pets', productName, main: 'main.cjs', version, license }))
    const [output] = await packager({
        dir: stage, out: resolve('build'), name: 'EntropyDropPets', platform: 'win32', arch: 'x64',
        overwrite: true, electronVersion: devDependencies.electron, asar: true, prune: false,
        extraResource: resolve('../LICENSE'),
        // Use the same paw icon in the application, tray and Windows Explorer.
        icon: resolve('Paw.ico'),
        win32metadata: { CompanyName: 'EntropyDrop', ProductName: productName, FileDescription: productName },
    })
    console.log('Packaged', output)
} finally {
    rmSync(stage, { recursive: true, force: true })
}
