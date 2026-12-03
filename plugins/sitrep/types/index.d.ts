/** A thumbnail ready to draw: a PNG (base64), its pixel size, a Raster fallback and the label beside it. */
export type Thumb = {
  png: string
  width: number
  height: number
  /** Cells wide at the thumbnail height. */
  columns: number
  /** Rows tall; absent on thumbnails stored when every one was 3 rows. */
  rows?: number
  /** Half-block Raster cells (RasterProps.cells), for terminals that draw no pictures; empty when not made. */
  cells: string
  label: string
}

declare module 'claude-code' {
  interface PluginState {
    sitrep: {
      /** Thumbnails by key (a Read's tool_use_id, or `msg:<hash>` of a prompt); null: no picture. */
      thumbnails: Record<string, Thumb[] | null>
      /** The `[Image #N]` chips in the prompt box's draft; their thumbnails sit under `draft:[Image #N]`. */
      draft: string[]
    }
  }
}
