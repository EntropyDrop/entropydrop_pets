import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { extname, join } from 'node:path'
import config from './config.json' with { type: 'json' }

export async function serve(web, directory, test) {
  const { host, port, hostname } = new URL(config.workshop)
  const session = { test, run: test ? randomUUID() : 'dev', token: randomUUID() }
  const manifest = JSON.parse(readFileSync(join(web, 'manifest.json')))
  const files = new Map()
  const mime = { '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png' }
  for (const key of Object.keys(manifest.files)) {
    if (key.startsWith('assets/')) files.set('/' + key, readFileSync(join(web, key)))
  }
  // Keep the manifest-verified bundle intact on disk.
  const editor = readFileSync(join(web, 'editor.html'), 'utf8')
  files.set('/editor.html', editor.replace('</head>', '<script src="./bridge.js"></script></head>'))
  files.set('/bridge.js', readFileSync(new URL('./bridge.js', import.meta.url)))
  mkdirSync(directory, { recursive: true })
  const server = createServer(async (req, res) => {
    const path = req.url.split('?')[0]
    const { headers, method } = req
    res.setHeader('Cache-Control', 'no-store')
    res.setHeader('X-Content-Type-Options', 'nosniff')
    if (headers.host !== host || (headers.origin && headers.origin !== config.workshop)) return res.writeHead(403).end()
    if (method === 'GET' && files.has(path)) {
      res.writeHead(200, { 'Content-Type': mime[extname(path)] || 'text/html; charset=utf-8' })
      return res.end(files.get(path))
    }
    if (headers['x-pets-runtime'] !== 'android') return res.writeHead(403).end()
    if (method === 'GET' && path === '/session') {
      return res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(session))
    }
    const match = /^\/exports\/(voxel(?:cat|pup)-[a-zA-Z0-9_-]{1,80}\.(?:json|glb))$/.exec(path)
    if (!match || method !== 'POST' || headers['x-pets-session'] !== session.token) {
      return res.writeHead(404).end()
    }
    try {
      let body = ''
      for await (const chunk of req) {
        body += chunk
        if (body.length > 16 * 1024 * 1024) return res.writeHead(413).end()
      }
      const bytes = Buffer.from(body, 'base64')
      if (!bytes.length || bytes.toString('base64') !== body) return res.writeHead(400).end()
      writeFileSync(join(directory, match[1]), bytes)
      console.log('Exported', match[1], bytes.length, 'bytes')
      res.writeHead(204).end()
    } catch (error) {
      console.error(error.message)
      res.writeHead(500).end()
    }
  })
  server.listen(Number(port), hostname)
  await once(server, 'listening')
  return server
}
