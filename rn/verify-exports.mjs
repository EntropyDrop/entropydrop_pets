import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

export function verifyExports(directory, motions) {
  const read = extension => readFileSync(join(directory, 'voxelcat-orange-tabby.' + extension))
  const project = JSON.parse(read('json').toString('utf8'))
  assert.equal(project.preset, 'orange-tabby')
  assert.equal(project.head, 'wide')

  const glb = read('glb')
  assert.equal(glb.toString('latin1', 0, 4), 'glTF')
  assert.equal(glb.readUInt32LE(4), 2)
  assert.equal(glb.readUInt32LE(8), glb.length)
  assert.equal(glb.toString('latin1', 16, 20), 'JSON')
  const end = 20 + glb.readUInt32LE(12)
  const model = JSON.parse(glb.toString('utf8', 20, end))
  assert.equal(model.asset.version, '2.0')
  assert.equal(glb.toString('latin1', end + 4, end + 8), 'BIN\0')
  const bytes = glb.readUInt32LE(end)
  assert.equal(end + 8 + bytes, glb.length)
  assert.equal(bytes, Math.ceil(model.buffers[0].byteLength / 4) * 4)
  assert.ok(model.buffers.length === 1 && !model.buffers[0].uri && model.meshes.length)
  assert.ok(model.bufferViews.every(view =>
    view.buffer === 0 && view.byteLength > 0 && (view.byteOffset ?? 0) + view.byteLength <= bytes))
  assert.ok(model.images.length && model.images.every(image => model.bufferViews[image.bufferView] && !image.uri))
  const head = model.nodes.findIndex(node => node.name === 'HeadRig')
  assert.equal(model.nodes[head]?.scale?.[0], 1.1, 'Expected the edited wide head in the GLB')

  assert.deepEqual(model.animations.map(clip => clip.name.toLowerCase()).sort(), [...motions].sort())
  const groom = model.animations.find(clip => clip.name === 'Groom')
  assert.ok(groom.channels.some(({ target, sampler }) => {
    if (target.node !== head || target.path !== 'rotation') return false
    const { input, output } = groom.samplers[sampler]
    return model.accessors[input].count > 1 && model.accessors[input].count === model.accessors[output].count
  }), 'Groom must animate the head')
  return { preset: project.preset, head: project.head, glbBytes: glb.length, animations: model.animations.length }
}
