registerProcessor('mic', class extends AudioWorkletProcessor {
  constructor() { super(); this.b = new Float32Array(1024); this.n = 0; }
  process([[x]]) {
    if (x) for (const v of x) { this.b[this.n++] = v; if (this.n === 1024) { this.port.postMessage(this.b.slice()); this.n = 0; } }
    return true;
  }
});
