import React, { useRef } from 'react'
import { StatusBar, Text } from 'react-native'
import { registerRootComponent } from 'expo'
import { File, Paths } from 'expo-file-system'
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context'
import { WebView } from 'react-native-webview'
import { workshop } from './config.json'

const source = { uri: workshop + '/editor.html?platform=android' }
const headers = { 'X-Pets-Runtime': 'android' }

// The editor uses the same v1 request/reply protocol as the packaged Android app.
function createHost() {
  let epoch = 0
  let state, file, session
  return async message => {
    const { version, type, species, json, filename, base64 } = message
    if (version !== 1) throw Error('Unsupported version')
    if (type === 'ready') {
      const response = await fetch(workshop + '/session', { headers })
      if (!response.ok) throw Error('Workshop session unavailable')
      session = await response.json()
      file = new File(Paths.document, session.test ? 'test.json' : 'workshop.json')
      state = file.exists ? JSON.parse(file.textSync()) : null
      if (state?.run !== session.run) state = { run: session.run, species: 'dog', dog: '', cat: '' }
      return { version, epoch: ++epoch, species: state.species, dog: state.dog, cat: state.cat }
    }
    if (!epoch || message.epoch !== epoch) return 'stale'
    if (type === 'save') {
      if (!['dog', 'cat'].includes(species) || typeof json !== 'string' || json.length > 65536 ||
          !/^[a-zA-Z0-9_-]{1,80}$/.test(JSON.parse(json)?.preset || '')) throw Error('Invalid pet')
      const next = { ...state, species, [species]: json }
      file.write(JSON.stringify(next))
      state = next
    } else if (type === 'exportFile') {
      if (!/^voxel(cat|pup)-[a-zA-Z0-9_-]{1,80}\.(json|glb)$/.test(filename) ||
          typeof base64 !== 'string' || base64.length > 16 * 1024 * 1024) throw Error('Invalid export')
      const output = new File(Paths.document, filename)
      output.write(base64, { encoding: 'base64' })
      // Copy the file read back from Android to the local developer's output folder.
      const response = await fetch(workshop + '/exports/' + filename, {
        method: 'POST', headers: { ...headers, 'X-Pets-Session': session.token },
        body: output.base64Sync(),
      })
      if (!response.ok) throw Error('Could not copy export')
    } else throw Error('Unknown request')
    return 'saved'
  }
}

function Workshop() {
  const web = useRef(null)
  const host = useRef(createHost())
  async function onMessage({ nativeEvent: { url, data } }) {
    // Android WebMessageListener reports the origin. Older WebViews send the full URL.
    if (url !== workshop && url !== source.uri) { console.warn("Blocked WebView origin", url); return }
    const message = JSON.parse(data)
    if (!Number.isSafeInteger(message.id)) return
    const reply = (result, error) => {
      const args = JSON.stringify([message.id, result, error])
      web.current?.injectJavaScript('window.voxelPetReply?.(...' + args + '); true;')
    }
    try { reply(await host.current(message)) }
    catch (error) { console.warn(message.type, error.message); reply(null, error.message) }
  }
  return (
    <SafeAreaProvider>
      <StatusBar barStyle="light-content" />
      <SafeAreaView style={{ flex: 1, backgroundColor: '#0d0d0f' }}>
        <WebView ref={web} source={source} onMessage={onMessage}
          onShouldStartLoadWithRequest={request => request.url === source.uri}
          originWhitelist={['*']} allowFileAccess={false} mixedContentMode="never"
          webviewDebuggingEnabled
          renderError={message => <Text style={{ color: 'white' }}>{message}</Text>}
        />
      </SafeAreaView>
    </SafeAreaProvider>
  )
}

registerRootComponent(Workshop)
