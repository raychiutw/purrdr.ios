import PurrdrCore
import SwiftTerm

extension Terminal {
    /// 把主機的重播餵進這個 terminal(#902):照協定先重設、把模擬器調成重播的 width×height 再餵(歷史與畫面是主機那個格數排的,
    /// 以手機的格數餵會折行錯亂、游標位置也不對),餵完還原成手機的格數(由模擬器重排),之後主機的整畫面 frame 再接上。
    /// 重設是為了重連:舊的畫面與 scrollback 不能疊在新歷史上。全程在同一次主執行緒呼叫內,中間不會排版。
    package func feedReplay(_ replay: TerminalReplay) {
        let phone = (cols: cols, rows: rows)
        feed(byteArray: [0x1B, 0x63])
        resize(cols: replay.columns, rows: replay.rows)
        feed(byteArray: Array(replay.bytes))
        resize(cols: phone.cols, rows: phone.rows)
    }
}
