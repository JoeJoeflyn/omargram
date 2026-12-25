import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// Core popout window orchestrator for OmarGram Telegram client
Panel {
  id: root
  moduleName: "omargram"
  ipcTarget: "omargram"
  manageIpc: false

  property var anchorItem: null
  property bool openedFromHotkey: false
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color danger: "#ef4444"
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color surface: Color.popups.background
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color accentForeground: (Color.accent.r * 0.299 + Color.accent.g * 0.587 + Color.accent.b * 0.114) > 0.65 ? "#101112" : "#ffffff"
  readonly property color accentForegroundDim: (Color.accent.r * 0.299 + Color.accent.g * 0.587 + Color.accent.b * 0.114) > 0.65 ? Qt.rgba(0.06, 0.07, 0.07, 0.75) : Qt.rgba(1, 1, 1, 0.75)

  // ---- State
  property bool isAuthorized: false
  property string userName: ""
  property string userUsername: ""
  property string userAvatar: ""
  property string userInitials: "ME"
  property int unreadCount: 0

  property var allChats: []
  property var filteredChats: []
  property string chatFilter: "all" // "all", "users", "groups", "channels"
  property string searchQuery: ""
  property bool sidebarCollapsed: false

  function toggleSidebar() {
    sidebarCollapsed = !sidebarCollapsed
  }

  property var selectedChat: null
  property var activeMessages: []
  property bool loadingMessages: false
  property bool messagesLoaded: false

  property var editingMessage: null
  property bool selectMode: false
  property var selectedMsgIds: []
  property bool forwardModalOpen: false
  property var forwardMsgIds: []
  property var attachedFile: null
  property bool filePickerOpen: false
  property string filePickerTab: "pictures"
  property var pickerFiles: []
  property var currentDirEntries: []
  property bool searchRecursive: false
  property string pickerCurrentPath: ""
  property string pickerParentPath: ""
  property string pickerSearchQuery: ""
  property bool pickerTruncated: false
  property int pickerTotal: 0
  property bool reopenAfterPick: false

  property var activeMediaViewer: null

  function openMediaViewer(path, type, msgData) {
    var pth = path || ""
    var thm = (msgData && msgData.media_thumb) ? msgData.media_thumb : pth
    if (!pth && msgData && msgData.id && msgData.chat_id) {
      var ext = (type === "video") ? ".mp4" : ((type === "sticker") ? ".webp" : ".jpg")
      pth = Quickshell.env("HOME") + "/.cache/omargram/media/" + (type || "photo") + "_" + msgData.id + "_" + msgData.chat_id + ext
    }
    activeMediaViewer = {
      path: pth,
      // A video's own file is no picture: its thumbnail is the message's, or none
      thumb: (type === "video") ? ((msgData && msgData.media_thumb) || "") : (thm || pth),
      type: type || "photo",
      message: msgData || null,
      info: (msgData && msgData.media_info) ? msgData.media_info : null
    }
  }

  function closeMediaViewer() {
    activeMediaViewer = null
  }

  function downloadMedia(chatId, messageId, mediaType) {
    if (!chatId || !messageId) return
    _dlTopicId = activeTopic ? String(activeTopic.id) : ""
    downloadMediaProc.running = false
    downloadMediaProc.command = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "download_media", String(chatId), String(messageId), mediaType || "video"]
    downloadMediaProc.running = true
  }

  function openMediaExternally(filePath, app) {
    if (!filePath) return
    openExtProc.running = false
    openExtProc.command = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "open_external", filePath, app || "xdg-open"]
    openExtProc.running = true
  }

  property string qrPath: ""
  property double qrTimestamp: 0

  readonly property bool messagesProcRunning: messagesProc.running
  readonly property bool dialogsProcRunning: dialogsProc.running

  property int consecutiveFailures: 0
  property bool daemonOffline: false

  function updatePollInterval() {
    if (consecutiveFailures <= 0) {
      pollTimer.interval = root.opened ? 1500 : 6000
    } else if (consecutiveFailures < 3) {
      pollTimer.interval = 10000
    } else if (consecutiveFailures < 6) {
      pollTimer.interval = 30000
    } else if (consecutiveFailures < 10) {
      pollTimer.interval = 60000
    } else {
      pollTimer.interval = 300000
    }
  }

  function resetFailures() {
    consecutiveFailures = 0
    daemonOffline = false
    updatePollInterval()
  }

  Component.onCompleted: {
    statusProc.running = true
  }

  onSearchQueryChanged: filterChatsList()
  onChatFilterChanged: filterChatsList()
  onAllChatsChanged: filterChatsList()

  function filterChatsList() {
    var list = allChats || []
    var q = searchQuery.trim().toLowerCase()

    if (chatFilter === "users") list = list.filter(function(c) { return c.is_user })
    else if (chatFilter === "groups") list = list.filter(function(c) { return c.is_group })
    else if (chatFilter === "channels") list = list.filter(function(c) { return c.is_channel })

    if (q) {
      list = list.filter(function(c) {
        var t = (c.title || "").toLowerCase()
        var u = (c.username || "").toLowerCase()
        var m = (c.last_message && c.last_message.text) ? c.last_message.text.toLowerCase() : ""
        return t.indexOf(q) !== -1 || u.indexOf(q) !== -1 || m.indexOf(q) !== -1
      })
    }
    filteredChats = list
  }

  // ---- Lifecycle
  function open() {
    openedFromHotkey = false
    setCenterHoverRevealSuppressed(false)
    root.controller.show()
    root.resetFailures()
    root.refresh()
  }

  function openFromHotkey() {
    openedFromHotkey = true
    root.controller.show()
    root.resetFailures()
    root.refresh()
    Qt.callLater(function() { if (root.opened) setCenterHoverRevealSuppressed(true) })
  }

  function close() {
    setCenterHoverRevealSuppressed(false)
    root.controller.hide()
    root.updatePollInterval()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.openFromHotkey()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function setCenterHoverRevealSuppressed(value) {
    if (root.bar && typeof root.bar.setCenterHoverRevealSuppressed === "function")
      root.bar.setCenterHoverRevealSuppressed(value)
    else if (root.bar && "centerHoverRevealSuppressed" in root.bar)
      root.bar.centerHoverRevealSuppressed = value
  }

  // ---- Actions
  function refresh() {
    if (!statusProc.running) statusProc.running = true
    if (!daemonOffline) {
      if (!dialogsProc.running) dialogsProc.running = true
      // Background refresh — don't show loading spinner. A load still running is left to
      // finish: restarting it on every poll meant a chat slower than the poll never loaded.
      if (selectedChat && !messagesProc.running && !needsTopic) {
        _loadingChatKey = String(selectedChat.id) + (activeTopic ? "_" + String(activeTopic.id) : "")
        _loadingTopicId = activeTopic ? String(activeTopic.id) : ""
        messagesProc.running = false
        var args = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "messages", String(selectedChat.id), "50"]
        if (activeTopic) args.push(String(activeTopic.id))
        messagesProc.command = args
        messagesProc.running = true
      }
    }
  }

  property var messagesCache: ({})

  function selectChat(chat) {
    if (!chat) return
    replyingTo = null
    editingMessage = null
    composerResetSeq++
    // Same chat clicked — just reopen topic list for forum chats
    if (selectedChat && selectedChat.id === chat.id) {
      if (chat.is_forum) {
        activeTopic = null
        if (topicsCache[String(chat.id)]) {
          forumTopics = topicsCache[String(chat.id)]
          // Restore previous topic or select first
          if (forumTopics.length > 0) {
            var lastId = lastTopicPerChat[String(chat.id)]
            var found = null
            if (lastId) {
              for (var i = 0; i < forumTopics.length; i++) {
                if (forumTopics[i].id === lastId) { found = forumTopics[i]; break }
              }
            }
            selectTopic(found || forumTopics[0])
          }
        }
        loadForumTopics(chat.id)
      }
      return
    }
    selectedChat = chat
    activeTopic = null
    _forumWithoutTopics = false
    if (chat.is_forum) {
      // A forum opens on a topic: the last one read, else the first. Its messages load with it;
      // the whole chat, every topic mixed, is never shown.
      var cachedTopics = topicsCache[String(chat.id)] || []
      forumTopics = cachedTopics
      if (cachedTopics.length > 0) {
        var lastId2 = lastTopicPerChat[String(chat.id)]
        var found2 = null
        for (var j = 0; lastId2 && j < cachedTopics.length; j++) {
          if (cachedTopics[j].id === lastId2) { found2 = cachedTopics[j]; break }
        }
        selectTopic(found2 || cachedTopics[0])
      } else {
        activeMessages = []
        loadingMessages = true
        messagesLoaded = false
      }
      loadForumTopics(chat.id)
      return
    }
    forumTopics = []
    // Show cached messages instantly if available
    var cacheKey = String(chat.id)
    if (messagesCache[cacheKey]) {
      activeMessages = messagesCache[cacheKey]
      loadingMessages = false
      messagesLoaded = true
    } else {
      activeMessages = []
      loadingMessages = true
      messagesLoaded = false
    }
    loadMessages(chat.id)
    markChatRead(chat.id)
  }

  function selectChatById(chatId) {
    // Compared as text: an id from IPC (a notification's "chat <id>") is a string, the
    // daemon's are numbers, and === never matched them, so a notification opened no chat
    for (var i = 0; i < allChats.length; i++) {
      if (String(allChats[i].id) === String(chatId)) {
        selectChat(allChats[i])
        break
      }
    }
  }

  property var replyingTo: null
  property int composerResetSeq: 0
  property double _optimisticSeq: 0
  property var _pendingChatId: null

  // ---- Forum Topics
  property var forumTopics: []
  property var activeTopic: null
  property bool loadingTopics: false
  property var topicsCache: ({})
  property var lastTopicPerChat: ({})
  // A forum group shows one topic at a time and a message goes to the topic shown. Until one is
  // picked (its topics still loading) nothing is shown or sent: the whole chat used to show,
  // mixed, and a message typed then went to General, or to whichever topic loaded first.
  readonly property bool needsTopic: !!(selectedChat && selectedChat.is_forum && !activeTopic && !_forumWithoutTopics)
  // A forum whose topics could not be listed is shown whole, and a message goes to General
  property bool _forumWithoutTopics: false

  Process {
    id: topicsProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var r = {}
        try { r = JSON.parse(text || "{}") } catch (e) {}
        // A reply for a chat no longer open is kept for that chat only. Taken for the open one,
        // another group's topics showed here and a message went to one of them.
        var forChat = r.chat_id !== undefined && r.chat_id !== null ? String(r.chat_id) : ""
        if (r.success && r.topics && forChat) root.topicsCache[forChat] = r.topics
        if (!root.selectedChat || (forChat && forChat !== String(root.selectedChat.id))) return
        root.loadingTopics = false
        if (!(r.success && r.topics) || r.topics.length === 0) {
          // No topics to choose from: show the chat whole, as before, rather than a spinner forever
          if (root.needsTopic && root.forumTopics.length === 0) {
            root._forumWithoutTopics = true
            root.loadMessages(root.selectedChat.id)
          }
          return
        }
        root.forumTopics = r.topics
        // Picked only while none is: a topic already open is never switched under the reader
        if (!root.activeTopic) {
          var lastId = root.lastTopicPerChat[String(root.selectedChat.id)]
          var found = null
          for (var i = 0; lastId && i < r.topics.length; i++) {
            if (r.topics[i].id === lastId) { found = r.topics[i]; break }
          }
          root.selectTopic(found || r.topics[0])
        }
      }
    }
  }

  function loadForumTopics(chatId) {
    if (!chatId) return
    // Show cached topics instantly
    var cacheKey = String(chatId)
    if (topicsCache[cacheKey]) {
      forumTopics = topicsCache[cacheKey]
      loadingTopics = false
    } else {
      loadingTopics = true
    }
    // Refresh in background
    topicsProc.running = false
    topicsProc.command = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "topics", String(chatId)]
    topicsProc.running = true
  }

  function selectTopic(topic) {
    activeTopic = topic
    var cacheKey = ""
    if (selectedChat) {
      lastTopicPerChat[String(selectedChat.id)] = topic.id
      cacheKey = String(selectedChat.id) + "_" + String(topic.id)
    }
    if (messagesCache[cacheKey]) {
      activeMessages = messagesCache[cacheKey]
      loadingMessages = false
      messagesLoaded = true
    } else {
      activeMessages = []
      loadingMessages = true
      messagesLoaded = false
    }
    if (selectedChat) {
      loadMessages(selectedChat.id)
      markChatRead(selectedChat.id)
    }
  }

  function clearTopic() {
    activeTopic = null
    var cacheKey = selectedChat ? String(selectedChat.id) : ""
    if (messagesCache[cacheKey]) {
      activeMessages = messagesCache[cacheKey]
      loadingMessages = false
      messagesLoaded = true
    } else {
      activeMessages = []
      loadingMessages = true
      messagesLoaded = false
    }
    if (selectedChat) loadMessages(selectedChat.id)
  }

  function clearTopicSelection() {
    activeTopic = null
    forumTopics = []
    if (selectedChat) loadMessages(selectedChat.id)
  }

  function replyToMessage(msg) {
    if (editingMessage) cancelEditingMessage()
    replyingTo = msg
  }

  function clearReply() {
    replyingTo = null
  }

  // wl-copy daemonizes to serve the clipboard; a managed Process reaps the
  // detached child on exit, silently revoking the selection. Must stay detached.
  function copyToClipboard(text) {
    if (!text) return
    Quickshell.execDetached(["wl-copy", text])
  }

  function closeActiveChat() {
    selectedChat = null
    activeMessages = []
    replyingTo = null
  }

  function deleteChat(chatId) {
    if (!chatId) return
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "delete_chat", String(chatId)])

    allChats = allChats.filter(function(c) { return c.id !== chatId })
    var dck = String(chatId)
    for (var k in messagesCache) { if (k.indexOf(dck + "_") === 0 || k === dck) delete messagesCache[k] }
    if (selectedChat && selectedChat.id === chatId) {
      closeActiveChat()
    }
  }

  function leaveChat(chatId) {
    if (!chatId) return
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "leave_chat", String(chatId)])

    allChats = allChats.filter(function(c) { return c.id !== chatId })
    var lck = String(chatId)
    for (var k2 in messagesCache) { if (k2.indexOf(lck + "_") === 0 || k2 === lck) delete messagesCache[k2] }
    if (selectedChat && selectedChat.id === chatId) {
      closeActiveChat()
    }
  }

  function reportSpamAndLeave(chatId) {
    if (!chatId) return
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "report_spam", String(chatId)])

    allChats = allChats.filter(function(c) { return c.id !== chatId })
    var rsk = String(chatId)
    for (var rk in messagesCache) { if (rk.indexOf(rsk + "_") === 0 || rk === rsk) delete messagesCache[rk] }
    if (selectedChat && selectedChat.id === chatId) {
      closeActiveChat()
    }
  }

  function deleteMessage(chatId, messageId) {
    if (!chatId || !messageId) return
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "delete_message", String(chatId), String(messageId)])

    // Optimistically remove message from list and cache
    activeMessages = activeMessages.filter(function(m) { return m.id !== messageId })
    var dk = String(chatId) + (activeTopic ? "_" + String(activeTopic.id) : "")
    if (messagesCache[dk]) {
      messagesCache[dk] = messagesCache[dk].filter(function(m) { return m.id !== messageId })
    }
  }

  // ---- Edit Message Actions
  function startEditingMessage(msg) {
    if (!msg) return
    if (replyingTo) clearReply()
    editingMessage = msg
  }

  function cancelEditingMessage() {
    editingMessage = null
  }

  function submitEditMessage(chatId, messageId, newText) {
    if (!chatId || !messageId || !newText) return
    editingMessage = null

    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "edit", String(chatId), String(messageId), newText])

    // Optimistically update message text in cache and activeMessages
    var updated = []
    for (var i = 0; i < activeMessages.length; i++) {
      var m = Object.assign({}, activeMessages[i])
      if (m.id === messageId) {
        m.text = newText
        m.is_edited = true
      }
      updated.push(m)
    }
    activeMessages = updated
    var ek = String(chatId) + (activeTopic ? "_" + String(activeTopic.id) : "")
    if (messagesCache[ek]) {
      messagesCache[ek] = updated
    }
  }

  // ---- Pin / Unpin Actions
  function pinMessage(chatId, messageId) {
    if (!chatId || !messageId) return
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "pin", String(chatId), String(messageId)])

    var updated = []
    for (var i = 0; i < activeMessages.length; i++) {
      var m = Object.assign({}, activeMessages[i])
      if (m.id === messageId) m.pinned = true
      updated.push(m)
    }
    activeMessages = updated
    var pk = String(chatId) + (activeTopic ? "_" + String(activeTopic.id) : "")
    if (messagesCache[pk]) messagesCache[pk] = updated
  }

  function unpinMessage(chatId, messageId) {
    if (!chatId) return
    var args = ["unpin", String(chatId)]
    if (messageId) args.push(String(messageId))
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", "")].concat(args))

    var updated = []
    for (var i = 0; i < activeMessages.length; i++) {
      var m = Object.assign({}, activeMessages[i])
      if (!messageId || m.id === messageId) m.pinned = false
      updated.push(m)
    }
    activeMessages = updated
    var uk = String(chatId) + (activeTopic ? "_" + String(activeTopic.id) : "")
    if (messagesCache[uk]) messagesCache[uk] = updated
  }

  // ---- Multi-Select Actions
  function enterSelectMode(initialMsgId) {
    selectMode = true
    selectedMsgIds = initialMsgId ? [initialMsgId] : []
  }

  function exitSelectMode() {
    selectMode = false
    selectedMsgIds = []
  }

  function toggleSelectMessage(msgId) {
    if (!selectMode) selectMode = true
    var list = (selectedMsgIds || []).slice()
    var idx = list.indexOf(msgId)
    if (idx >= 0) {
      list.splice(idx, 1)
    } else {
      list.push(msgId)
    }
    selectedMsgIds = list
  }

  function isMessageSelected(msgId) {
    return (selectedMsgIds || []).indexOf(msgId) >= 0
  }

  function deleteSelectedMessages() {
    if (!selectedChat || !selectedMsgIds || selectedMsgIds.length === 0) return
    var toDelete = selectedMsgIds.slice()
    var cid = selectedChat.id

    var args = ["delete_batch", String(cid)].concat(toDelete.map(String))
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", "")].concat(args))

    activeMessages = activeMessages.filter(function(m) { return toDelete.indexOf(m.id) < 0 })
    var bk = String(cid) + (activeTopic ? "_" + String(activeTopic.id) : "")
    if (messagesCache[bk]) {
      messagesCache[bk] = messagesCache[bk].filter(function(m) { return toDelete.indexOf(m.id) < 0 })
    }
    exitSelectMode()
  }

  function copySelectedMessagesText() {
    if (!selectedMsgIds || selectedMsgIds.length === 0) return
    var texts = []
    for (var i = 0; i < activeMessages.length; i++) {
      if (selectedMsgIds.indexOf(activeMessages[i].id) >= 0) {
        var m = activeMessages[i]
        texts.push((m.sender_name ? m.sender_name + ": " : "") + (m.text || ""))
      }
    }
    if (texts.length > 0) {
      copyToClipboard(texts.reverse().join("\n\n"))
    }
    exitSelectMode()
  }

  // ---- Forward Message Actions
  function openForwardDialog(msgIds) {
    if (!msgIds || msgIds.length === 0) return
    forwardMsgIds = msgIds
    forwardModalOpen = true
  }

  function closeForwardDialog() {
    forwardModalOpen = false
    forwardMsgIds = []
  }

  function executeForward(toChatId) {
    if (!selectedChat || !toChatId || !forwardMsgIds || forwardMsgIds.length === 0) return
    var fromCid = selectedChat.id
    var ids = forwardMsgIds.slice()

    var args = ["forward", String(fromCid), String(toChatId)].concat(ids.map(String))
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", "")].concat(args))

    closeForwardDialog()
    exitSelectMode()
  }

  function normEmoji(e) {
    if (!e) return ""
    return String(e).replace(/\uFE0F/g, "")
  }

  function displayEmoji(e) {
    if (!e) return ""
    var n = normEmoji(e)
    if (n === "\u2764" || n === "❤") return "❤️"
    return e
  }

  function sendReactionBackend(chatId, messageId, emoticon) {
    if (!chatId || !messageId) return
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "reaction", String(chatId), String(messageId), emoticon || "clear"])
  }

  function sendReaction(chatId, messageId, emoticon) {
    if (!chatId || !messageId) return

    var normInput = normEmoji(emoticon)
    var currentChosen = null

    // Find if user already has an active chosen reaction on this message
    for (var i = 0; i < activeMessages.length; i++) {
      if (activeMessages[i].id === messageId) {
        var rx = activeMessages[i].reactions || []
        for (var k = 0; k < rx.length; k++) {
          if (rx[k].chosen) {
            currentChosen = normEmoji(rx[k].emoticon)
            break
          }
        }
        break
      }
    }

    var isRemoving = (normInput === "clear" || normInput === "remove" || currentChosen === normInput)
    var targetEmoticon = isRemoving ? "clear" : (normInput || "👍")

    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "reaction", String(chatId), String(messageId), targetEmoticon])

    // Optimistically update message reaction in cache ONLY (do not reassign activeMessages to avoid ListView scroll resets)
    if (messagesCache[chatId]) {
      var updated = []
      for (var i = 0; i < messagesCache[chatId].length; i++) {
        var m = Object.assign({}, messagesCache[chatId][i])
        if (m.id === messageId) {
          var rList = []
          var rawList = m.reactions || []
          for (var j = 0; j < rawList.length; j++) {
            var item = Object.assign({}, rawList[j])
            var itemNorm = normEmoji(item.emoticon)
            if (item.chosen) {
              item.count = Math.max(0, item.count - 1)
              item.chosen = false
            }
            if (itemNorm === targetEmoticon && !isRemoving) {
              item.count += 1
              item.chosen = true
            }
            if (item.count > 0) {
              item.emoticon = displayEmoji(item.emoticon)
              rList.push(item)
            }
          }
          if (!isRemoving && targetEmoticon && targetEmoticon !== "clear" && !rList.some(function(r) { return normEmoji(r.emoticon) === targetEmoticon })) {
            rList.push({ emoticon: displayEmoji(emoticon), count: 1, chosen: true })
          }
          m.reactions = rList
        }
        updated.push(m)
      }
      messagesCache[chatId] = updated
    }
  }

  function loadMessages(chatId) {
    if (!chatId) return
    _loadingChatKey = String(chatId) + (activeTopic ? "_" + String(activeTopic.id) : "")
    _loadingTopicId = activeTopic ? String(activeTopic.id) : ""
    // Only show spinner if no cached messages
    if (!messagesCache[_loadingChatKey]) {
      loadingMessages = true
    }
    messagesProc.running = false
    var args = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "messages", String(chatId), "50"]
    if (activeTopic) args.push(String(activeTopic.id))
    messagesProc.command = args
    messagesProc.running = true
  }

  function sendMessageToActiveChat(text) {
    if (!text || !selectedChat || needsTopic) return
    var cid = selectedChat.id
    
    var now = new Date()
    var hours = now.getHours()
    var mins = now.getMinutes()
    var timeStr = (hours < 10 ? "0" + hours : hours) + ":" + (mins < 10 ? "0" + mins : mins)

    var repId = replyingTo ? String(replyingTo.id) : ""
    var repSender = replyingTo ? (replyingTo.sender_name || "") : ""
    var repText = replyingTo ? (replyingTo.text || (replyingTo.media_type ? "Media" : "")) : ""
    
    var optMsg = {
      id: Date.now() * 1000 + ((_optimisticSeq++) % 1000),
      chat_id: cid,
      sender_name: userName || "You",
      sender_avatar: userAvatar,
      sender_initials: userInitials,
      sender_color: Color.accent,
      text: text,
      time: timeStr,
      date: "Today",
      out: true,
      status: "sent",
      is_read: false,
      media_type: "",
      media_path: "",
      reply_to_msg_id: repId ? Number(repId) : null,
      reply_to_sender: repSender,
      reply_to_text: repText
    }
    
    var cacheKey = String(cid) + (activeTopic ? "_" + String(activeTopic.id) : "")
    var currentMsgs = [optMsg].concat(activeMessages)
    activeMessages = currentMsgs
    messagesCache[cacheKey] = currentMsgs

    var sendArgs = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "send", String(cid), text]
    if (activeTopic) sendArgs.push("--topic", String(activeTopic.id))
    if (repId) sendArgs.push("--reply-to", repId)
    _addPending(cacheKey, optMsg, sendArgs)
    root.runSend(sendArgs, optMsg.id)
    clearReply()
  }

  // ---- Messages on their way. Each stays shown until its send has finished: a poll in
  // between used to drop it (it vanished, then came back once Telegram had it, or never if the
  // send failed). A failed one stays, marked, and a click on it sends it again.
  property var _pendingOut: []      // [{ key, msg, cmd }]
  property var _sendsInFlight: []   // optimistic ids, in the order their sends started

  function _addPending(key, msg, cmd) {
    _pendingOut = _pendingOut.concat([{ key: key, msg: msg, cmd: cmd }])
  }

  function _withPending(key, msgs) {
    var ids = {}
    for (var i = 0; i < msgs.length; i++) ids[msgs[i].id] = true
    var extra = []
    for (var j = _pendingOut.length - 1; j >= 0; j--) {
      var pe = _pendingOut[j]
      if (pe.key === key && !ids[pe.msg.id]) extra.push(pe.msg)
    }
    return extra.length ? extra.concat(msgs) : msgs
  }

  function _setPendingStatus(optId, status) {
    var updated = null
    _pendingOut = _pendingOut.map(function(pe) {
      if (pe.msg.id !== optId) return pe
      updated = Object.assign({}, pe.msg, { status: status })
      return { key: pe.key, msg: updated, cmd: pe.cmd }
    })
    if (!updated) return
    activeMessages = activeMessages.map(function(m) { return m.id === optId ? updated : m })
  }

  function _settleSend(optId, ok) {
    if (optId === undefined || optId === null) return
    if (ok) _pendingOut = _pendingOut.filter(function(pe) { return pe.msg.id !== optId })
    else _setPendingStatus(optId, "failed")
  }

  function retrySend(optId) {
    for (var i = 0; i < _pendingOut.length; i++) {
      if (_pendingOut[i].msg.id === optId && _pendingOut[i].msg.status === "failed") {
        _setPendingStatus(optId, "sent")
        runSend(_pendingOut[i].cmd, optId)
        return
      }
    }
  }

  function attachFile(path) {
    if (!path) return
    var parts = path.split("/")
    var fname = parts[parts.length - 1]
    var isImg = /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(fname)
    attachedFile = {
      path: path,
      name: fname,
      preview: fileUrl(path),
      isImage: isImg
    }
    composerFocusSeq++
  }

  function clearAttachedFile() {
    attachedFile = null
  }

  function checkAndPasteClipboardImage() {
    pasteImageProc.running = false
    pasteImageProc.running = true
  }

  function openFilePicker(tab) {
    filePickerTab = tab || "pictures"
    pickerSearchQuery = ""
    searchRecursive = false
    filePickerOpen = true
    loadPickerFiles(filePickerTab)
  }

  // When a picked-from file was last changed, so the one just saved stands out:
  // "just now", "5 min ago", "today 14:32", "yesterday 09:10", "Nov 3, 18:05", "Nov 3, 2025".
  function fileAge(mtime, nowMs) {
    if (!mtime) return ""
    var d = new Date(mtime * 1000)
    var now = new Date(nowMs !== undefined ? nowMs : Date.now())
    var secs = Math.floor((now.getTime() - d.getTime()) / 1000)
    if (secs >= 0 && secs < 60) return "just now"
    if (secs >= 0 && secs < 3600) return Math.floor(secs / 60) + " min ago"
    var day = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
    var hm = Qt.formatDateTime(d, "hh:mm")
    if (d.getTime() >= day && d.getTime() < day + 86400000) return "today " + hm
    if (d.getTime() >= day - 86400000 && d.getTime() < day) return "yesterday " + hm
    if (d.getFullYear() === now.getFullYear()) return Qt.formatDateTime(d, "MMM d") + ", " + hm
    return Qt.formatDateTime(d, "MMM d, yyyy")
  }

  function fileMeta(entry) {
    if (!entry) return ""
    var parts = []
    if (entry.is_dir) parts.push("Folder")
    else {
      if (entry.dir) parts.push(entry.dir)
      if (entry.size) parts.push(entry.size >= 1024 * 1024 ? (entry.size / (1024 * 1024)).toFixed(1) + " MB" : Math.max(1, Math.round(entry.size / 1024)) + " KB")
    }
    var age = fileAge(entry.mtime)
    if (age) parts.push(age)
    return parts.join(" • ")
  }

  function loadPickerFiles(tab) {
    if (tab === "pictures" || tab === "downloads" || tab === "home") filePickerTab = tab
    pickerSearchQuery = ""
    pickerFilesProc.running = false
    pickerFilesProc.command = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "list_files", tab]
    pickerFilesProc.running = true
  }

  function searchPickerFiles(query) {
    pickerSearchQuery = query
    if (!query || query.trim() === "") {
      root.pickerFiles = root.currentDirEntries
      return
    }
    var q = query.trim().toLowerCase()
    
    // 1. Instant fff-style in-memory filter (0ms latency, zero lag, zero process spawns)
    var localMatches = []
    if (root.currentDirEntries && root.currentDirEntries.length > 0) {
      for (var i = 0; i < root.currentDirEntries.length; i++) {
        var e = root.currentDirEntries[i]
        if (e && e.name && e.name.toLowerCase().indexOf(q) !== -1) {
          localMatches.push(e)
        }
      }
    }
    root.pickerFiles = localMatches

    // 2. If recursive search mode is enabled, run background fd search across subfolders
    if (root.searchRecursive) {
      searchFilesProc.running = false
      searchFilesProc.command = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "search", query.trim(), filePickerTab]
      searchFilesProc.running = true
    }
  }

  function runDeepSearch() {
    if (!pickerSearchQuery || pickerSearchQuery.trim() === "") return
    searchRecursive = true
    searchFilesProc.running = false
    searchFilesProc.command = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "search", pickerSearchQuery.trim(), filePickerTab]
    searchFilesProc.running = true
  }

  function closeFilePicker() {
    filePickerOpen = false
    pickerSearchQuery = ""
    searchRecursive = false
  }

  // The system file chooser, for any file the in-panel list does not show. The panel steps
  // aside while it is up (it holds the keyboard) and comes back with the file attached.
  // `opened` is read-only: assigning it threw here, so this never got as far as the chooser.
  function openNativeFilePicker() {
    closeFilePicker()
    reopenAfterPick = true
    root.close()
    pickFileProc.running = false
    pickFileProc.running = true
  }

  // A local path as a URL Image can load: "#", "?" or "%" in a file name broke "file://" + path
  function fileUrl(path) {
    if (!path) return ""
    return "file://" + String(path).split("/").map(encodeURIComponent).join("/")
  }

  // Composer.qml focuses its input when this changes: after a file is attached, for the caption
  property int composerFocusSeq: 0

  function sendFileToActiveChat(filePath, caption) {
    if (!filePath || !selectedChat || needsTopic) return
    var cid = selectedChat.id
    
    var now = new Date()
    var hours = now.getHours()
    var mins = now.getMinutes()
    var timeStr = (hours < 10 ? "0" + hours : hours) + ":" + (mins < 10 ? "0" + mins : mins)
    
    var parts = filePath.split("/")
    var fname = parts[parts.length - 1]
    var isImg = /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(fname)
    
    var repId = replyingTo ? String(replyingTo.id) : ""
    var repSender = replyingTo ? (replyingTo.sender_name || "") : ""
    var repText = replyingTo ? (replyingTo.text || (replyingTo.media_type ? "Media" : "")) : ""

    var optMsg = {
      id: Date.now() * 1000 + ((_optimisticSeq++) % 1000),
      chat_id: cid,
      sender_name: userName || "You",
      sender_avatar: userAvatar,
      sender_initials: userInitials,
      sender_color: Color.accent,
      text: caption || "",
      time: timeStr,
      date: "Today",
      out: true,
      status: "sent",
      is_read: false,
      media_type: isImg ? "photo" : "document",
      media_path: isImg ? filePath : "",
      reply_to_msg_id: repId ? Number(repId) : null,
      reply_to_sender: repSender,
      reply_to_text: repText
    }
    
    var fileCacheKey = String(cid) + (activeTopic ? "_" + String(activeTopic.id) : "")
    var currentMsgs = [optMsg].concat(activeMessages)
    activeMessages = currentMsgs
    messagesCache[fileCacheKey] = currentMsgs
    clearAttachedFile()

    var cmd = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "send_file", String(cid), filePath]
    if (caption) cmd.push(caption)
    else cmd.push("")
    if (repId) cmd.push("--reply-to", repId)
    if (activeTopic) cmd.push("--topic", String(activeTopic.id))
    clearReply()

    _addPending(fileCacheKey, optMsg, cmd)
    root.runSend(cmd, optMsg.id)
  }

  function markChatRead(chatId) {
    if (!chatId) return
    var args = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "mark_read", String(chatId)]
    if (activeTopic) args.push(String(activeTopic.id))
    root.runAction(args)

    var target = null
    for (var i = 0; i < allChats.length; i++) {
      if (String(allChats[i].id) === String(chatId)) {
        target = allChats[i]
        break
      }
    }
    if (!target || !target.unread_count) return
    var unreadDelta = target.unread_count || 0
    target.unread_count = 0
    filterChatsList()
    if (unreadDelta > 0) {
      unreadCount = Math.max(0, unreadCount - unreadDelta)
    }

    // Clear topic unread count
    if (activeTopic && forumTopics.length > 0) {
      var topics = []
      for (var j = 0; j < forumTopics.length; j++) {
        var t = Object.assign({}, forumTopics[j])
        if (t.id === activeTopic.id) t.unread_count = 0
        topics.push(t)
      }
      forumTopics = topics
    }
  }

  function startQrLogin() {
    qrProc.running = false
    qrProc.command = [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "start_qr"]
    qrProc.running = true
  }

  function sendPhoneCode(phone) {
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "send_code", phone])
  }

  function submitCode(code, pwd) {
    var args = ["submit_code", code]
    if (pwd) args.push(pwd)
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", "")].concat(args))
  }

  function logout() {
    root.runAction([Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "logout"])
    isAuthorized = false
    selectedChat = null
    allChats = []
    activeMessages = []
    startQrLogin()
  }

  // ---- Processes
  Process {
    id: statusProc
    command: [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          var wasAuth = root.isAuthorized
          if (d.running === true) {
            root.resetFailures()
            root.isAuthorized = d.authorized === true
            // Once the chat list is in, it is the one source of the count (it leaves out the
            // chat being read); taking the daemon's total here too made the badge alternate.
            if (root.allChats.length === 0) root.unreadCount = d.unread_total || 0
            if (d.user) {
              root.userName = d.user.name || ""
              root.userUsername = d.user.username || ""
              root.userAvatar = d.user.avatar || ""
              root.userInitials = d.user.initials || "ME"
            }
            if (d.authorized === false && root.opened && !root.qrPath) {
              root.startQrLogin()
            } else if (!wasAuth && root.isAuthorized) {
              dialogsProc.running = true
            }
          } else {
            root.consecutiveFailures++
            root.daemonOffline = true
            root.updatePollInterval()
          }
        } catch (e) {
          root.consecutiveFailures++
          root.daemonOffline = true
          root.updatePollInterval()
        }
      }
    }
  }

  property string _lastChatsDigest: ""

  Process {
    id: dialogsProc
    command: [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "dialogs", "40"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.success && d.chats) {
            root.resetFailures()
            if (root.selectedChat) {
              for (var k = 0; k < d.chats.length; k++) {
                if (String(d.chats[k].id) === String(root.selectedChat.id)) {
                  d.chats[k].unread_count = 0
                }
              }
            }
            var digest = JSON.stringify(d.chats)
            if (root._lastChatsDigest !== digest) {
              root._lastChatsDigest = digest
              root.allChats = d.chats
              if (root.selectedChat) {
                for (var si = 0; si < d.chats.length; si++) {
                  if (String(d.chats[si].id) === String(root.selectedChat.id)) {
                    root.selectedChat = d.chats[si]
                    break
                  }
                }
              }
            }
            if (root._pendingChatId !== null && root._pendingChatId !== undefined) {
              root.selectChatById(root._pendingChatId)
              if (root.selectedChat && String(root.selectedChat.id) === String(root._pendingChatId)) root._pendingChatId = null
            }
            var count = 0
            if (d.chats) {
              for (var ci = 0; ci < d.chats.length; ci++) {
                count += (d.chats[ci].unread_count || 0)
              }
            }
            root.unreadCount = count
          } else if (d.cooldown || d.fail_count || !d.success) {
            root.consecutiveFailures++
            root.daemonOffline = true
            root.updatePollInterval()
          }
        } catch (e) {
          root.consecutiveFailures++
          root.daemonOffline = true
          root.updatePollInterval()
        }
      }
    }
  }

  property string _lastMsgDigest: ""
  property string _loadingChatKey: ""
  property string _loadingTopicId: ""
  property string _dlTopicId: ""


  Process {
    id: messagesProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.success && d.messages && d.chat_id) {
            var respKey = String(d.chat_id) + (root._loadingTopicId ? "_" + root._loadingTopicId : "")
            // Messages still being sent stay on top of what Telegram returned
            var shown = root._withPending(respKey, d.messages || [])
            root.messagesCache[respKey] = shown
            // Only update if this response is for the chat we're currently viewing
            if (root.selectedChat && respKey === root._loadingChatKey) {
              var digest = JSON.stringify(shown)
              // Skip reassigning activeMessages when nothing changed: a JS-array
              // model reassignment resets the ListView's contentY, which snaps the
              // view back to the latest message every poll (1500ms) and breaks scrolling.
              if (digest !== root._lastMsgDigest) {
                root._lastMsgDigest = digest
                root.activeMessages = shown
              }
              root.messagesLoaded = true
              root.loadingMessages = false
            }
          } else {
            root.messagesLoaded = true
            root.loadingMessages = false
          }
        } catch (e) {
          root.messagesLoaded = true
          root.loadingMessages = false
        }
      }
    }
  }

  // Sends and other changes (react, edit, pin, delete, mark read...) each run one after
  // another, in order, on their own process. Starting one used to stop the one still running,
  // so a second message or reaction within a moment of the first lost the first, though the
  // panel already showed it done.
  property var _actionQueue: []
  property var _sendQueue: []
  function runAction(cmd) { _enqueue(_actionQueue, actionProc, { cmd: cmd }) }
  function runSend(cmd, optId) { _enqueue(_sendQueue, sendProc, { cmd: cmd, optId: optId }) }
  function _enqueue(queue, proc, item) {
    queue.push(item)
    if (!proc.running) _runNextIn(queue, proc)
  }
  function _runNextIn(queue, proc) {
    if (queue.length === 0) return
    var item = queue.shift()
    if (proc === sendProc) _sendsInFlight.push(item.optId)
    proc.command = item.cmd
    proc.running = true
  }

  Process {
    id: sendProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var d = {}
        try { d = JSON.parse(text || "{}") } catch (e) {}
        // Sends run one at a time, so the oldest still in flight is the one that finished
        root._settleSend(root._sendsInFlight.shift(), d.success === true)
        if (d.success && root.selectedChat) root.loadMessages(root.selectedChat.id)
      }
    }
    onExited: root._runNextIn(root._sendQueue, sendProc)
  }

  Process {
    id: qrProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.success && d.qr_path) {
            root.qrPath = d.qr_path
            root.qrTimestamp = Date.now()
          }
        } catch (e) {}
      }
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.requires_password) {
            authView.waitingFor2Fa = true
            authView.waitingForCode = false
          } else if (d.success && authView.waitingFor2Fa) {
            authView.waitingFor2Fa = false
            authView.authCode = ""
            authView.twoFaPassword = ""
          } else if (d.error && !d.success) {
            authView.authError = d.error
          }
        } catch (e) {}
      }
    }
    onExited: root._runNextIn(root._actionQueue, actionProc)
  }

  Process {
    id: pasteImageProc
    command: [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "paste_image"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.success && d.has_image && d.file_path) {
            root.attachFile(d.file_path)
          }
        } catch (e) {}
      }
    }
  }

  Process {
    id: pickFileProc
    command: [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "pick_file"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.success && d.file_path && !d.cancelled) {
            root.attachFile(d.file_path)
          }
        } catch (e) {}
        if (root.reopenAfterPick) {
          root.reopenAfterPick = false
          root.openFromHotkey()
        }
      }
    }
  }

  Process {
    id: pickerFilesProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.success && d.entries) {
            root.currentDirEntries = d.entries
            root.pickerFiles = d.entries
            root.pickerCurrentPath = d.current_path || ""
            root.pickerParentPath = d.parent_path || ""
            root.pickerTotal = Number(d.total) || d.entries.length
            root.pickerTruncated = d.truncated === true
          }
        } catch (e) {}
      }
    }
  }

  Process {
    id: searchFilesProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.success && d.entries) {
            root.pickerFiles = d.entries
          }
        } catch (e) {}
      }
    }
  }

  Process {
    id: downloadMediaProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.success && d.file_path) {
            if (root.activeMediaViewer && root.activeMediaViewer.message && root.activeMediaViewer.message.id === d.message_id) {
              var updated = Object.assign({}, root.activeMediaViewer)
              updated.path = d.file_path
              root.activeMediaViewer = updated
            }
            if (root.selectedChat && root.selectedChat.id === d.chat_id) {
              var msgs = []
              for (var i = 0; i < root.activeMessages.length; i++) {
                var m = Object.assign({}, root.activeMessages[i])
                if (m.id === d.message_id) {
                  m.media_path = d.file_path
                  if (m.media_info) m.media_info.is_downloaded = true
                }
                msgs.push(m)
              }
              root.activeMessages = msgs
              var cacheKey = String(d.chat_id) + (root._dlTopicId ? "_" + root._dlTopicId : "")
              if (root.messagesCache[cacheKey]) root.messagesCache[cacheKey] = msgs
            }
          }
        } catch(e) {}
      }
    }
  }

  Process {
    id: openExtProc
  }

  // Background Poll Timer
  Timer {
    id: pollTimer
    interval: root.opened ? 1500 : 6000
    running: true; repeat: true; triggeredOnStart: true
    onTriggered: root.refresh()
  }

  // Opens the panel on a chat: a notification's "omarchy-shell omargram chat <id>". The IPC
  // target itself lives in BarWidget.qml, so it answers before the panel was first opened.
  function openChat(chatId) {
    root.openFromHotkey()
    root._pendingChatId = chatId
    root.selectChatById(chatId)
    if (root.selectedChat && String(root.selectedChat.id) === String(chatId)) root._pendingChatId = null
  }

  // ---- Popup Window
  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: false
    contentWidth: panel.fittedContentWidth(Style.space(760))
    contentHeight: panel.fittedContentHeight(Style.space(520), Style.space(640))

    onOpenChanged: {
      if (open) {
        root.resetFailures()
        root.refresh()
      } else {
        root.updatePollInterval()
      }
    }

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent

      onCloseRequested: {
        if (root.activeMediaViewer !== null) root.closeMediaViewer()
        else if (root.forwardModalOpen) root.closeForwardDialog()
        else if (root.filePickerOpen) root.closeFilePicker()
        else if (root.selectedChat) root.closeActiveChat()
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }

      BorderSurface {
        anchors.fill: parent
        radius: Style.cornerRadius * 1.5
        color: Color.popups.background
        borderSpec: Border.flat(Qt.rgba(1, 1, 1, 0.08), 1)
        clip: true

        // 1. Auth View (When not logged in)
        AuthView {
          id: authView
          visible: !root.isAuthorized
          p: root
        }

        // 2. Main Two-Column Layout (When logged in)
        Item {
          id: mainView
          visible: root.isAuthorized
          anchors.fill: parent
          anchors.margins: Style.space(8)

          // Left Chats Sidebar
          ChatList {
            id: chatListComp
            p: root
          }

          // Vertical Separator
          Rectangle {
            id: centerDivider
            anchors.left: chatListComp.right
            anchors.leftMargin: Style.space(8)
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: Qt.rgba(1, 1, 1, 0.07)
          }

          // Right Chat Stream / Message Area
          Item {
            id: rightPane
            anchors.left: centerDivider.right
            anchors.leftMargin: Style.space(8)
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom

            // Empty state (No chat selected)
            Column {
              visible: !root.selectedChat
              anchors.centerIn: parent
              spacing: Style.space(12)

              BorderSurface {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Style.space(58); height: Style.space(58)
                radius: width / 2.0
                color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.15)
                borderSpec: Border.flat(Color.accent, 1)

                Text {
                  anchors.centerIn: parent
                  text: "\uf2c6"
                  color: Color.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title * 1.5
                }
              }

              Text {
                textFormat: Text.PlainText
                text: "Select a conversation to start chatting"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: true
                anchors.horizontalCenter: parent.horizontalCenter
              }

              Text {
                textFormat: Text.PlainText
                text: "Encrypted MTProto connection via official Telegram API"
                color: Qt.darker(root.dim, 1.2)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                anchors.horizontalCenter: parent.horizontalCenter
              }
            }

            // Active Chat Conversation Area
            MessageView {
              id: messageViewComp
              visible: root.selectedChat !== null
              p: root
              // Reset pinned index only when chat or topic changes
              Connections {
                target: root
                function onSelectedChatChanged() { messageViewComp.pinnedIndex = 0 }
                function onActiveTopicChanged() { messageViewComp.pinnedIndex = 0 }
              }
            }
          }
        }
      }
    }

    // Forward Message Modal
    Item {
      id: forwardModal
      visible: root.forwardModalOpen
      anchors.fill: parent
      z: 999

      Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.6)
        MouseArea {
          anchors.fill: parent
          onClicked: root.closeForwardDialog()
        }
      }

      BorderSurface {
        width: Style.space(380)
        height: Style.space(460)
        anchors.centerIn: parent
        radius: Style.space(12)
        color: root.surface
        borderSpec: Border.flat(root.dim, 1)

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(14)
          spacing: Style.space(10)

          // Header
          Row {
            width: parent.width
            Text {
              text: "Forward to..."
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              width: parent.width - Style.space(30)
            }
            BorderSurface {
              width: Style.space(24); height: Style.space(24)
              radius: width / 2
              color: closeFwdM.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12) : "transparent"
              borderSpec: Border.none
              Text {
                anchors.centerIn: parent
                text: "\uf00d"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.space(12)
              }
              MouseArea {
                id: closeFwdM
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.closeForwardDialog()
              }
            }
          }

          // Search bar
          BorderSurface {
            width: parent.width
            height: Style.space(32)
            radius: Style.space(6)
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
            borderSpec: Border.none

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(8)
              spacing: Style.space(6)

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf002"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.space(11)
              }

              TextInput {
                id: fwdSearchInput
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - Style.space(24)
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                selectByMouse: true
                clip: true
                Text {
                  visible: !fwdSearchInput.text && !fwdSearchInput.activeFocus
                  text: "Search chats..."
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }
              }
            }
          }

          // Chats list
          ListView {
            width: parent.width
            height: Style.space(340)
            clip: true
            spacing: Style.space(4)
            model: {
              var q = fwdSearchInput.text.trim().toLowerCase()
              var list = root.allChats || []
              if (q) {
                list = list.filter(function(c) {
                  return (c.title || "").toLowerCase().indexOf(q) >= 0 || (c.username || "").toLowerCase().indexOf(q) >= 0
                })
              }
              return list
            }

            delegate: BorderSurface {
              id: fwdChatRow
              required property var modelData
              required property int index
              width: parent.width
              height: Style.space(44)
              radius: Style.space(6)
              color: fwdRowM.containsMouse ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.15) : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.03)
              borderSpec: Border.none

              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(10)

                // Avatar
                BorderSurface {
                  width: Style.space(30); height: Style.space(30)
                  anchors.verticalCenter: parent.verticalCenter
                  radius: width / 2
                  color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.2)
                  borderSpec: Border.none
                  clip: true

                  Image {
                    visible: modelData.avatar !== "" && modelData.avatar !== undefined
                    anchors.fill: parent
                    source: modelData.avatar ? "file://" + modelData.avatar : ""
                    fillMode: Image.PreserveAspectCrop
                  }
                  Text {
                    visible: !modelData.avatar
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: modelData.initials || "TG"
                    color: Color.accent
                    font.family: root.fontFamily
                    font.pixelSize: Style.space(10)
                    font.bold: true
                  }
                }

                // Title
                Column {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - Style.space(45)
                  spacing: Style.space(2)

                  Text {
                    text: modelData.title || "Chat"
                    textFormat: Text.PlainText
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                    elide: Text.ElideRight
                    width: parent.width
                  }
                  Text {
                    text: modelData.username ? "@" + modelData.username : (modelData.is_channel ? "Channel" : (modelData.is_group ? "Group" : "User"))
                    textFormat: Text.PlainText
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                    width: parent.width
                  }
                }
              }

              MouseArea {
                id: fwdRowM
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.executeForward(modelData.id)
                }
              }
            }
          }
        }
      }
    }

    // In-Panel File & Media Picker Modal
    Item {
      id: filePickerModal
      visible: root.filePickerOpen
      anchors.fill: parent
      z: 1000

      Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.65)
        MouseArea {
          anchors.fill: parent
          onClicked: root.closeFilePicker()
        }
      }

      BorderSurface {
        // Never bigger than the panel: at a fixed 520x500 it ran past a smaller one
        width: Math.min(Style.space(520), parent.width - Style.space(24))
        height: Math.min(Style.space(500), parent.height - Style.space(24))
        anchors.centerIn: parent
        radius: Style.space(12)
        color: root.surface
        borderSpec: Border.flat(root.dim, 1)

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(14)
          spacing: Style.space(8)

          // Header
          Row {
            width: parent.width
            Text {
              text: "Attach Media & Files"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              width: parent.width - Style.space(30)
            }
            BorderSurface {
              width: Style.space(24); height: Style.space(24)
              radius: width / 2
              color: closeFilePickerM.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12) : "transparent"
              borderSpec: Border.none
              Text {
                anchors.centerIn: parent
                text: "\uf00d"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.space(12)
              }
              MouseArea {
                id: closeFilePickerM
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.closeFilePicker()
              }
            }
          }

          // Live Search Bar
          BorderSurface {
            width: parent.width
            height: Style.space(34)
            radius: Style.space(6)
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
            borderSpec: Border.controlSpec(pickerSearchInput.activeFocus ? "focused" : "normal", root.foreground, Color.accent)

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(8)
              spacing: Style.space(6)

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf002"
                color: Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.space(12)
              }

              TextInput {
                id: pickerSearchInput
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - Style.space(48)
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                selectByMouse: true
                clip: true

                Text {
                  visible: !pickerSearchInput.text && !pickerSearchInput.activeFocus
                  text: "Type to search files (e.g. screenshot, image, pdf)..."
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                onTextChanged: {
                  searchDebounceTimer.restart()
                }

                Keys.onReturnPressed: {
                  root.runDeepSearch()
                }
                Keys.onEscapePressed: {
                  root.closeFilePicker()
                }

                Timer {
                  id: searchDebounceTimer
                  interval: 60
                  repeat: false
                  onTriggered: root.searchPickerFiles(pickerSearchInput.text)
                }
              }

              Text {
                visible: pickerSearchInput.text !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf00d"
                color: clearSearchM.containsMouse ? root.danger : root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.space(11)

                MouseArea {
                  id: clearSearchM
                  anchors.fill: parent
                  anchors.margins: -4
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    pickerSearchInput.text = ""
                    root.loadPickerFiles(root.filePickerTab)
                  }
                }
              }
            }
          }

          // Scope / Shortcuts Bar
          Row {
            width: parent.width
            spacing: Style.space(6)

            Repeater {
              model: [
                { id: "pictures", label: "Pictures", icon: "\uf03e" },
                { id: "downloads", label: "Downloads", icon: "\uf019" },
                { id: "home", label: "Home", icon: "\uf015" }
              ]

              delegate: BorderSurface {
                required property var modelData
                height: Style.space(26)
                radius: Style.space(6)
                color: root.filePickerTab === modelData.id ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.2) : (tabM.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.1) : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04))
                borderSpec: root.filePickerTab === modelData.id ? Border.controlSpec("active", root.foreground, Color.accent) : Border.none
                implicitWidth: tabRow.implicitWidth + Style.space(14)

                Row {
                  id: tabRow
                  anchors.centerIn: parent
                  spacing: Style.space(5)

                  Text {
                    text: modelData.icon
                    color: root.filePickerTab === modelData.id ? Color.accent : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption * 0.9
                  }

                  Text {
                    text: modelData.label
                    color: root.filePickerTab === modelData.id ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption * 0.9
                    font.bold: root.filePickerTab === modelData.id
                  }
                }

                MouseArea {
                  id: tabM
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    // A tab shows that folder. Keeping the search filtered the folder shown
                    // before, so the results did not belong to the tab picked.
                    root.filePickerTab = modelData.id
                    pickerSearchInput.text = ""
                    root.loadPickerFiles(modelData.id)
                  }
                }
              }
            }

            // Any other file, through the system file chooser
            BorderSurface {
              height: Style.space(26)
              radius: Style.space(6)
              implicitWidth: browseRow.implicitWidth + Style.space(14)
              color: browseM.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.1) : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
              borderSpec: Border.none

              Row {
                id: browseRow
                anchors.centerIn: parent
                spacing: Style.space(5)
                Text {
                  text: ""
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption * 0.9
                }
                Text {
                  text: "Browse…"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption * 0.9
                }
              }

              MouseArea {
                id: browseM
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openNativeFilePicker()
              }
            }
          }

          // Path / Search Status Bar
          BorderSurface {
            width: parent.width
            height: Style.space(28)
            radius: Style.space(6)
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
            borderSpec: Border.none

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.space(6)
              anchors.rightMargin: Style.space(6)
              spacing: Style.space(6)

              // Up button (when browsing)
              BorderSurface {
                visible: pickerSearchInput.text === "" && root.pickerParentPath !== ""
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(20); height: Style.space(20)
                radius: Style.space(4)
                color: upBtnM.containsMouse ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.2) : "transparent"
                borderSpec: Border.none

                Text {
                  anchors.centerIn: parent
                  text: "\uf062"
                  color: Color.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.space(10)
                }

                MouseArea {
                  id: upBtnM
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (root.pickerParentPath) root.loadPickerFiles(root.pickerParentPath)
                  }
                }
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - (upBtnM.parent.visible ? Style.space(28) : 0)
                text: pickerSearchInput.text !== "" ? ("Search results for \"" + pickerSearchInput.text + "\" (" + (root.pickerFiles ? root.pickerFiles.length : 0) + " matches)") : root.pickerCurrentPath.replace(/^\/home\/[^\/]+/, "~")
                textFormat: Text.PlainText
                color: pickerSearchInput.text !== "" ? Color.accent : root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption * 0.95
                elide: Text.ElideMiddle
              }
            }
          }

          // Files & Folders List
          ListView {
            id: pickerList
            width: parent.width
            // What the modal has left below the bars, the note under the list included
            height: Math.max(Style.space(60), parent.height - y - (pickerTruncNote.visible ? pickerTruncNote.height + parent.spacing : 0))
            clip: true
            spacing: Style.space(4)
            model: root.pickerFiles

            delegate: BorderSurface {
              id: fileRow
              required property var modelData
              required property int index
              width: parent.width
              height: Style.space(44)
              radius: Style.space(6)
              color: fileRowM.containsMouse ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.15) : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.03)
              borderSpec: fileRowM.containsMouse ? Border.flat(Color.accent, 1) : Border.none

              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(10)

                // Thumbnail / Icon
                BorderSurface {
                  width: Style.space(32); height: Style.space(32)
                  anchors.verticalCenter: parent.verticalCenter
                  radius: Style.space(6)
                  color: Qt.rgba(0, 0, 0, 0.3)
                  borderSpec: Border.none
                  clip: true

                  Image {
                    visible: !modelData.is_dir && modelData.is_image
                    anchors.fill: parent
                    source: (!modelData.is_dir && modelData.is_image) ? root.fileUrl(modelData.path) : ""
                    fillMode: Image.PreserveAspectCrop
                    sourceSize.width: 64
                    sourceSize.height: 64
                    asynchronous: true
                    cache: true
                    smooth: true
                  }

                  Text {
                    visible: modelData.is_dir || !modelData.is_image
                    anchors.centerIn: parent
                    text: modelData.is_dir ? "\uf07b" : "\uf15b"
                    color: modelData.is_dir ? "#eab308" : Color.accent
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                  }
                }

                // Info
                Column {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - Style.space(50)
                  spacing: Style.space(2)

                  Text {
                    text: modelData.name || "File"
                    textFormat: Text.PlainText
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: modelData.is_dir
                    elide: Text.ElideRight
                    width: parent.width
                  }

                  Text {
                    text: root.fileMeta(modelData)
                    textFormat: Text.PlainText
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption * 0.85
                    elide: Text.ElideRight
                    width: parent.width
                  }
                }
              }

              MouseArea {
                id: fileRowM
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (modelData.is_dir) {
                    pickerSearchInput.text = ""
                    root.loadPickerFiles(modelData.path)
                  } else {
                    root.attachFile(modelData.path)
                    root.closeFilePicker()
                  }
                }
              }
            }
          }

          // A folder with more entries than are listed says so; they were dropped silently
          Text {
            id: pickerTruncNote
            visible: root.pickerTruncated && pickerSearchInput.text === ""
            width: parent.width
            textFormat: Text.PlainText
            text: "Showing the newest " + root.pickerFiles.length + " of " + root.pickerTotal + ". Search, or Browse… for the rest."
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption * 0.85
            elide: Text.ElideRight
          }
        }
      }
    }

    // 5. Fullscreen Media Viewer Modal (Photos & Videos)
    MediaModal {
      id: mediaModalComp
      p: root
      z: 10000
    }
  }
}
