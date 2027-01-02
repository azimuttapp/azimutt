import browser from 'webextension-polyfill'

browser.action.onClicked.addListener(() => browser.tabs.create({ url: 'https://azimutt.app/last' }))
