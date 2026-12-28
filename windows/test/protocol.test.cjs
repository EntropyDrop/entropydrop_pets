const { test } = require('node:test')
const assert = require('node:assert/strict')
const { parseExport, parseSave, hit } = require('../app/protocol.cjs')
const catalog = { dog: { presets: [{ id: 'corgi' }] }, cat: { presets: [{ id: 'siamese' }] } }

test('mouse mask uses bottom-left coordinates and passes transparent edges through', () => {
    const mask = Buffer.alloc(1152)
    mask[20 * 12 + 2] = 1
    const bounds = { x: -90, y: 10, width: 192, height: 192 }
    assert.equal(hit(mask, bounds, { x: -58, y: 160 }), true)
    assert.equal(hit(mask, bounds, { x: -56, y: 162 }), true)
    assert.equal(hit(mask, bounds, { x: -58, y: 50 }), false)
    assert.equal(hit(mask, bounds, { x: -90, y: 10 }), false)
})
test('breed belongs to the right species, no path or arbitrary file writes', () => {
    const json = JSON.stringify({ preset: 'siamese' })
    const base64 = Buffer.from(json).toString('base64')
    assert.throws(() => parseSave({ species: 'dog', json }, catalog))
    assert.equal(parseExport({ filename: 'voxelcat-siamese.json', base64 }, catalog).toString(), json)
    for (const filename of ['..\\bad.json', 'voxelcat-a.js', 'voxelpup-a.json', 'voxelcat-a.glb']) {
        assert.throws(() => parseExport({ filename, base64 }, catalog))
    }
})
