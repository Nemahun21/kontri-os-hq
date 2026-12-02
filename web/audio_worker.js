/* LAME / lamejs 1.2.1, unmodified separately installed dependency (LGPL).
 * Source: https://github.com/zhuker/lamejs ; https://lame.sourceforge.io/
 */
'use strict';
self.onmessage = ({ data }) => {
  try {
    importScripts('lame.min.js');
    if (typeof lamejs === 'undefined') throw new Error('Local LAME encoder is missing.');
    const input = new Int16Array(data.samples);
    const encoder = new lamejs.Mp3Encoder(1, data.rate, 96);
    const chunks = [];
    let total = 0;
    const append = (buffer) => {
      if (!buffer.length) return;
      const bytes = Uint8Array.from(buffer);
      chunks.push(bytes);
      total += bytes.length;
    };
    for (let start = 0; start < input.length; start += 1152) {
      append(encoder.encodeBuffer(input.subarray(start, start + 1152)));
    }
    append(encoder.flush());
    if (!total) throw new Error('Encoder returned no audio.');
    const output = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) { output.set(chunk, offset); offset += chunk.length; }
    self.postMessage({ bytes: output.buffer }, [output.buffer]);
  } catch (error) {
    self.postMessage({ error: String(error.message || error) });
  }
};
