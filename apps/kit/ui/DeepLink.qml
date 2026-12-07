pragma Singleton
import QtQuick
import Quickshell

// DeepLink bridges internal `omunculus://` links activated in Markdown prose
// to the hosting app's navigator while keeping the UI kit decoupled from app state.
Singleton {
  id: root

  signal activated(string url)

  function open(url) {
    const text = String(url || "").trim()
    if (/^omunculus:\/\//i.test(text))
      activated(text)
  }
}
