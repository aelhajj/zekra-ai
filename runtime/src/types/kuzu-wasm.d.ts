/** Type declarations for @kuzu/kuzu-wasm (no official types). */
declare module "@kuzu/kuzu-wasm" {
  interface KuzuResult {
    getAll(): Promise<Record<string, unknown>[]>
  }

  interface KuzuConnection {
    execute(query: string): Promise<KuzuResult>
    close(): void
  }

  interface KuzuDatabase {
    close(): void
  }

  interface KuzuFS {
    writeFile(path: string, data: string): void
  }

  interface KuzuWasm {
    Database(): Promise<KuzuDatabase>
    Connection(db: KuzuDatabase): Promise<KuzuConnection>
    FS: KuzuFS
  }

  export default function kuzu_wasm(): Promise<KuzuWasm>
}
