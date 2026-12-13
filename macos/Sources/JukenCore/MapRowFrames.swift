import Foundation

/// Penyusun frame tulis 1 baris peta (`WriteCommand`, spec bagian 4.3).
///
/// Format (bukti IL `Form1.SetTextTelemetri IL_0177–IL_0220`, contoh `2602`):
///
///     2602;<core>;<tpsIdx>;v0;v1;...;v60\r\n     (61 nilai RPM)
///
/// `<core>` = id peta aktif ECU — app resmi mengambilnya dari telemetri `A603`
/// (idx 3, `mapping_live`). Nilai dikirim dalam bentuk MENTAH sesuai struct
/// (`i16` FuelBase, `u16` InjTmg/IgnTmg, `i8` FuelCor1).
///
/// Catatan: format terpetakan penuh hanya utk `2602`; `2601/2603/2605` diasumsikan
/// simetris (opcode yang sama-sama menyimpan 1 tabel per baris). Verifikasi dengan
/// ECU sebelum andalkan (baca ulang + CRC).
public enum MapRowFrames {

    /// Frame tulis 1 baris; nil bila tabel tidak punya opcode tulis.
    /// - Parameters:
    ///   - row: indeks baris TPS 0..20
    ///   - values: 61 nilai mentah kolom RPM (harus `MapTable.cols`)
    public static func writeRow(table: MapTableId, core: Int, row: Int, values: [Int]) -> String? {
        guard let opcode = table.saveOpcode, values.count == MapTable.cols else { return nil }
        var param = "\(core);\(row)"
        for v in values { param += ";\(v)" }
        return FrameCodec.buildLine(command: opcode, param: param)
    }

    /// Baris berubah: `[(tabel, baris, frame)]` — hanya tabel dgn opcode tulis
    /// dan baris yang nilainya berbeda dari kondisi baca awal.
    public static func writeDiff(original: EcuMap, edited: EcuMap, core: Int) -> [(MapTableId, Int, String)] {
        var out: [(MapTableId, Int, String)] = []
        for id in MapTableId.allCases {
            guard id.saveOpcode != nil,
                  let orig = original.table(id),
                  let edit = edited.table(id)
            else { continue }
            for row in orig.changedRows(vs: edit) {
                let base = row * MapTable.cols
                let rowValues = Array(edit.values[base..<(base + MapTable.cols)])
                if let frame = writeRow(table: id, core: core, row: row, values: rowValues) {
                    out.append((id, row, frame))
                }
            }
        }
        return out
    }

    /// Jumlah baris berbeda (untuk label UI "N baris berubah").
    public static func changedRowCount(original: EcuMap, edited: EcuMap) -> Int {
        writeDiff(original: original, edited: edited, core: 0).count
    }
}
