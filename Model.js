function formatDeviceName(name) {
  if (!name) return ""
  return String(name).replace(/[-_]+/g, " ")
}

function isFlat(profile) {
  return profile === "flat"
}
