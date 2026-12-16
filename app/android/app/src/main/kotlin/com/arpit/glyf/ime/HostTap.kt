package com.arpit.glyf.ime

/** A tap in the chat's text box (or a caret move there) while Search is
 *  open leaves Search for the letters, unless the keyboard itself just wrote
 *  a result there, which moves the caret too (16 Dec 2026). */
object HostTap {
    const val OWN_WRITE_MS = 500L

    fun leavesSearch(sinceOwnWriteMs: Long): Boolean = sinceOwnWriteMs > OWN_WRITE_MS
}
