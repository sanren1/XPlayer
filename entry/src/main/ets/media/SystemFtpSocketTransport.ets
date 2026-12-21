import { fileIo as fs } from '@kit.CoreFileKit';
import { connection, socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { FTP_TIMEOUT_MS, FtpNetworkSource } from './FtpNetworkSource';
import type { FtpAddress, FtpSocket, FtpSocketTransport } from './FtpNetworkSource';
import { ReadOnlyNetworkError } from './ReadOnlyNetworkSource';

class SystemFtpSocket implements FtpSocket {
  private readonly tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
  private readonly buffer: Uint8Array;
  private written: number = 0;
  private consumed: number = 0;
  private ended: boolean = false;
  private failed: boolean = false;
  private waiter: (() => void) | undefined;
  private connecting: Promise<void> | undefined;
  private closing: Promise<void> | undefined;

  private readonly onMessage: (info: socket.SocketMessageInfo) => void = (info: socket.SocketMessageInfo): void => {
    if (this.ended || this.written === this.buffer.length) return;
    const data: Uint8Array = new Uint8Array(info.message);
    const count: number = Math.min(data.length, this.buffer.length - this.written);
    if (count === 0) return;
    this.buffer.set(data.subarray(0, count), this.written);
    this.written += count;
    this.wake();
  };
  private readonly onClose: () => void = (): void => {
    this.ended = true;
    this.wake();
  };
  private readonly onError: (error: Error) => void = (_error: Error): void => {
    this.failed = true;
    this.onClose();
  };

  constructor(receiveLimit: number) {
    this.buffer = new Uint8Array(receiveLimit);
  }

  async connect(peer: FtpAddress, port: number): Promise<void> {
    this.tcp.on('close', this.onClose);
    this.tcp.on('error', this.onError);
    this.tcp.on('message', this.onMessage);
    this.connecting = this.tcp.connect({
      address: { address: peer.address, family: peer.family, port },
      timeout: FTP_TIMEOUT_MS
    });
    await this.connecting;
    if (this.closing === undefined) await this.tcp.setExtraOptions({ socketTimeout: FTP_TIMEOUT_MS });
  }

  send(command: string): Promise<void> {
    return this.tcp.send({ data: command, encoding: 'UTF-8' });
  }

  async read(): Promise<Uint8Array | undefined> {
    if (this.consumed === this.written && !this.ended && this.written < this.buffer.length) {
      await new Promise<void>((resolve): void => { this.waiter = resolve; });
    }
    if (this.failed) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'socket');
    if (this.consumed === this.written) return undefined;
    const available: Uint8Array = this.buffer.subarray(this.consumed, this.written);
    this.consumed = this.written;
    return available;
  }

  close(): Promise<void> {
    if (this.closing === undefined) {
      this.onClose();
      this.closing = this.release();
    }
    return this.closing;
  }

  private async release(): Promise<void> {
    // A connect still in progress may create its native descriptor after a premature close.
    try { await this.connecting; } catch (_) { }
    try { this.tcp.off('message', this.onMessage); } catch (_) { }
    try { this.tcp.off('close', this.onClose); } catch (_) { }
    try { this.tcp.off('error', this.onError); } catch (_) { }
    await this.tcp.close();
  }

  private wake(): void {
    const waiter: (() => void) | undefined = this.waiter;
    this.waiter = undefined;
    if (waiter !== undefined) waiter();
  }
}

class SystemFtpStreamSocket implements FtpSocket {
  private readonly tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
  private readonly queue: Uint8Array[] = [];
  private head: number = 0;
  private ended: boolean = false;
  private failed: boolean = false;
  private waiter: (() => void) | undefined;
  private connecting: Promise<void> | undefined;
  private closing: Promise<void> | undefined;

  private readonly onMessage: (info: socket.SocketMessageInfo) => void = (info: socket.SocketMessageInfo): void => {
    if (this.ended) return;
    const data: Uint8Array = new Uint8Array(info.message);
    if (data.length === 0) return;
    this.queue.push(data);
    this.wake();
  };
  private readonly onClose: () => void = (): void => {
    this.ended = true;
    this.wake();
  };
  private readonly onError: (error: Error) => void = (_error: Error): void => {
    this.failed = true;
    this.onClose();
  };

  async connect(peer: FtpAddress, port: number): Promise<void> {
    this.tcp.on('close', this.onClose);
    this.tcp.on('error', this.onError);
    this.tcp.on('message', this.onMessage);
    this.connecting = this.tcp.connect({
      address: { address: peer.address, family: peer.family, port },
      timeout: FTP_TIMEOUT_MS
    });
    await this.connecting;
    if (this.closing === undefined) {
      await this.tcp.setExtraOptions({ socketTimeout: FTP_TIMEOUT_MS, receiveBufferSize: 262144 });
    }
  }

  send(command: string): Promise<void> {
    return this.tcp.send({ data: command, encoding: 'UTF-8' });
  }

  async read(): Promise<Uint8Array | undefined> {
    if (this.head === this.queue.length && !this.ended) {
      await new Promise<void>((resolve): void => { this.waiter = resolve; });
    }
    if (this.failed) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'socket');
    if (this.head === this.queue.length) return undefined;
    const chunk: Uint8Array = this.queue[this.head];
    this.head += 1;
    if (this.head === this.queue.length) {
      this.queue.length = 0;
      this.head = 0;
    } else if (this.head >= 64) {
      this.queue.splice(0, this.head);
      this.head = 0;
    }
    return chunk;
  }

  close(): Promise<void> {
    if (this.closing === undefined) {
      this.onClose();
      this.closing = this.release();
    }
    return this.closing;
  }

  private async release(): Promise<void> {
    try { await this.connecting; } catch (_) { }
    try { this.tcp.off('message', this.onMessage); } catch (_) { }
    try { this.tcp.off('close', this.onClose); } catch (_) { }
    try { this.tcp.off('error', this.onError); } catch (_) { }
    await this.tcp.close();
  }

  private wake(): void {
    const waiter: (() => void) | undefined = this.waiter;
    this.waiter = undefined;
    if (waiter !== undefined) waiter();
  }
}

class SystemFtpSocketTransport implements FtpSocketTransport {
  async resolve(host: string): Promise<FtpAddress> {
    const addresses: connection.NetAddress[] = await connection.getAddressesByName(host);
    for (const address of addresses) {
      const family: number | undefined = address.family;
      if (family === 1 || family === 2) return { address: address.address, family };
    }
    throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'resolve');
  }

  createSocket(receiveLimit: number): FtpSocket {
    return new SystemFtpSocket(receiveLimit);
  }

  createStreamSocket(): FtpSocket {
    return new SystemFtpStreamSocket();
  }

  async writeFd(fd: number, bytes: Uint8Array): Promise<void> {
    const buffer: ArrayBuffer = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength
      ? bytes.buffer as ArrayBuffer
      : bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    for (let written: number = 0; written < buffer.byteLength;) {
      const slice: ArrayBuffer = written === 0 ? buffer : buffer.slice(written);
      const n: number = await fs.write(fd, slice);
      if (n <= 0) throw new Error('NETWORK_COPY_WRITE');
      written += n;
    }
  }

  decodeUtf8(bytes: Uint8Array): string {
    return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
  }
}

export function createSystemFtpSource(): FtpNetworkSource {
  return new FtpNetworkSource(new SystemFtpSocketTransport());
}
