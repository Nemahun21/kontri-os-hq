/* HQ Test1: audio conversion happens in the local browser, not on a server.
 * Encoder: LAME via lamejs 1.2.1 (LGPL); https://lame.sourceforge.io/
 */
(() => {
  'use strict';
  const workerUrl = new URL('audio_worker.js', document.currentScript.src);
  window.kontriosConvertAudioToMp3 = async (source) => {
    if (!(source instanceof Uint8Array) || source.byteLength > 15 * 1024 * 1024) {
      throw new Error('Choose a recording up to 15 MB.');
    }
    const context = new AudioContext({ sampleRate: 44100 });
    let decoded;
    try {
      decoded = await context.decodeAudioData(source.slice().buffer);
    } finally {
      await context.close().catch(() => {});
    }
    if (!decoded.length || decoded.duration > 600) {
      throw new Error('Use a recording no longer than 10 minutes.');
    }
    // Mix channels to mono for narration; never change playback speed.
    const samples = new Int16Array(decoded.length);
    const channels = Array.from({ length: decoded.numberOfChannels }, (_, i) => decoded.getChannelData(i));
    for (let i = 0; i < samples.length; i++) {
      let value = 0;
      for (const channel of channels) value += channel[i];
      value = Math.max(-1, Math.min(1, value / channels.length));
      samples[i] = value < 0 ? Math.round(value * 32768) : Math.round(value * 32767);
    }
    return new Promise((resolve, reject) => {
      const worker = new Worker(workerUrl);
      const finish = (error, bytes) => {
        clearTimeout(timer);
        worker.terminate();
        if (error) reject(new Error(error)); else resolve(new Uint8Array(bytes));
      };
      const timer = setTimeout(() => finish('MP3 encoding timed out.'), 180000);
      worker.onmessage = ({ data }) => finish(data.error, data.bytes);
      worker.onerror = (event) => finish(event.message || 'MP3 encoder could not load.');
      worker.postMessage({ samples: samples.buffer, rate: decoded.sampleRate }, [samples.buffer]);
    });
  };
})();
