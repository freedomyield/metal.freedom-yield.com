// webp の頭から横の画素を読む（VP8・VP8L・VP8X）。読めない形は null（呼ぶ側が落とす）。
export function readWebpWidthPx(bytes) {
  if (bytes.length < 30 || bytes.toString("ascii", 0, 4) !== "RIFF" || bytes.toString("ascii", 8, 12) !== "WEBP") return null;
  const chunk = bytes.toString("ascii", 12, 16);
  if (chunk === "VP8 ") {
    const isKeyFrame = bytes[23] === 0x9d && bytes[24] === 0x01 && bytes[25] === 0x2a;
    return isKeyFrame ? bytes.readUInt16LE(26) & 0x3fff : null;
  }
  if (chunk === "VP8L") {
    return bytes[20] === 0x2f ? (bytes.readUInt32LE(21) & 0x3fff) + 1 : null;
  }
  if (chunk === "VP8X") {
    return bytes.readUIntLE(24, 3) + 1;
  }
  return null;
}
