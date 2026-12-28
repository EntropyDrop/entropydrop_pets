const isSpecies = value => value === 'dog' || value === 'cat'

function parseSave(message, catalog) {
    const { species, json } = message
    if (!isSpecies(species) || typeof json !== 'string' || Buffer.byteLength(json) > 65536) throw Error('Invalid save')
    const { preset } = JSON.parse(json)
    if (!catalog[species].presets.some(item => item.id === preset)) throw Error('Unknown breed')
    return { species, json }
}

function parseExport({ filename, base64 }, catalog) {
    if (typeof filename !== 'string' || !/^voxel(cat|pup)-[a-zA-Z0-9_-]{1,80}\.(glb|json)$/.test(filename) ||
        typeof base64 !== 'string' || base64.length > 16 * 1024 * 1024) throw Error('Invalid export')
    const data = Buffer.from(base64, 'base64')
    if (filename.endsWith('.glb')) {
        if (data.length < 12 || data.toString('ascii', 0, 4) !== 'glTF' || data.readUInt32LE(8) !== data.length) throw Error('Invalid GLB')
    } else parseSave({ species: filename.startsWith('voxelcat') ? 'cat' : 'dog', json: data.toString() }, catalog)
    return data
}

// The shared projection has its origin in the bottom left. Windows starts at the top.
function hit(mask, bounds, point) {
    const x = Math.floor(96 * (point.x - bounds.x) / bounds.width)
    const y = 95 - Math.floor(96 * (point.y - bounds.y) / bounds.height)
    if (x < 0 || y < 0 || x >= 96 || y >= 96 || mask?.length !== 1152) return false
    for (let row = Math.max(0, y - 1); row <= Math.min(95, y + 1); row++) {
        for (let col = Math.max(0, x - 1); col <= Math.min(95, x + 1); col++) {
            if (mask[row * 12 + (col >> 3)] & (1 << (col & 7))) return true
        }
    }
    return false
}
module.exports = { parseExport, parseSave, hit }
