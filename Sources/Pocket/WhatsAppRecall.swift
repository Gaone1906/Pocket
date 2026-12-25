import Foundation

let whatsAppRecall = #"""
const pull = (name) => { try { return window.require(name) } catch { return null } };
const C = pull("WAWebCollections"), D = pull("WAWebDBMessageFindLocal");
if (!C?.Chat?.getModelsArray || !D?.msgFindBefore) return { problem: "modules missing" };
const text = (value) => value == null ? "" : String(value);
const chats = C.Chat.getModelsArray();
const wanted = tag.match(/(?:^|[^a-z])(?:true|false)_([^_]+@[^_]+)/)?.[1] || tag;
const chat = chats.find((chat) => text(chat.id) === wanted);
if (!chat) return { problem: "chat not matched" };
if (chat.isLocked) return { problem: "locked chat" };
const labels = { image: "Photo", video: "Video", ptv: "Video note", ptt: "Voice note", audio: "Audio", sticker: "Sticker", document: "Document", location: "Location",
  live_location: "Live location", vcard: "Contact", multi_vcard: "Contacts", poll_creation: "Poll", event_creation: "Event", revoked: "Message deleted" };
const spoken = new Set(["chat", "interactive", "list", "list_response", "buttons_response", "template_button_reply", "native_flow_response"]);
const nameOf = (id) => { const who = C.Contact.get(id); return text(who?.name || who?.pushname || who?.formattedName) };
const words = (m) => {
  if (m.isViewOnce) return "View-once message";
  let said = spoken.has(m.type) ? text(m.body || m.caption) : [labels[m.type], text(m.caption || m.pollName || m.eventName)].filter(Boolean).join(": ");
  for (const id of m.mentionedJidList || []) { const name = nameOf(id); if (id?.user && name) said = said.replaceAll("@" + id.user, "@" + name) }
  return said;
};
const group = text(chat.id).endsWith("@g.us");
const stored = chat.lastReceivedKey ? (await D.msgFindBefore({ anchor: chat.lastReceivedKey, count: Math.min(count + 10, 60) })).messages || [] : [];
const byId = new Map();
for (const m of [...stored, ...chat.msgs.getModelsArray()]) if (m?.id && (spoken.has(m.type) || labels[m.type])) byId.set(text(m.id), m);
const messages = [...byId.values()].sort((a, b) => a.t - b.t).slice(-count).map((m) => {
  const mine = !!m.id.fromMe;
  return { id: text(m.id), text: words(m).slice(0, 6000), mine, at: m.t, who: group && !mine ? nameOf(m.author || m.from) : "" };
}).filter((m) => m.text);
return { chat: text(chat.id), unread: Math.max(chat.unreadCount || 0, 0), messages };
"""#
