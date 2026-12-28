#!/usr/bin/env python3
"""Two-pass assembler for the TBK9119 16-bit Protocol Emulator ASIC."""
import re
import sys
from pathlib import Path

JMP_CONDS = {
    "!X": 1, "X--": 2, "!Y": 3, "Y--": 4, "X!=Y": 5, "PIN": 6, "!OSRE": 7
}
MOV_REGS = {"X": 0, "Y": 1, "OSR": 2, "ISR": 3, "PINS": 4, "PINDIRS": 5, "ZERO": 5}
SET_DSTS = {"PINS": 0, "PINDIRS": 1, "X": 2, "Y": 3, "IRQ": 4, "OEBUS": 5}


def assemble(source: str) -> dict:
    side_bits = 0
    wrap_bot = 0
    wrap_top = None
    labels = {}
    raw_lines = []

    # --- Pass 1: collect directives, labels, and PC addresses ---
    pc = 0
    for lineno, line in enumerate(source.splitlines(), 1):
        line = line.split(";", 1)[0].strip()
        if not line:
            continue
        if line.startswith("."):
            parts = line.split()
            d = parts[0].lower()
            if d == ".side_bits":
                side_bits = int(parts[1])
            elif d == ".wrap_target":
                wrap_bot = pc
            elif d == ".wrap":
                wrap_top = pc - 1
            else:
                raise ValueError(f"Line {lineno}: unknown directive {d}")
            continue
        if line.endswith(":"):
            labels[line[:-1].strip()] = pc
            continue
        raw_lines.append((lineno, pc, line))
        pc += 1

    if wrap_top is None:
        wrap_top = max(0, pc - 1)

    # --- Pass 2: encode each instruction into a 16-bit integer ---
    words = []
    delay_bits = 5 - side_bits
    max_side = (1 << side_bits) - 1
    max_delay = (1 << delay_bits) - 1

    for lineno, cur_pc, text in raw_lines:
        delay = 0
        side = 0

        # Extract optional [delay]
        m_del = re.search(r"\[(\d+)\]", text)
        if m_del:
            delay = int(m_del.group(1))
            text = (text[:m_del.start()] + text[m_del.end():]).strip()

        # Extract optional SIDE <val>
        m_side = re.search(r"\bSIDE\s+(\d+)\b", text, re.IGNORECASE)
        if m_side:
            side = int(m_side.group(1))
            text = (text[:m_side.start()] + text[m_side.end():]).strip()

        if side > max_side or delay > max_delay:
            raise ValueError(f"Line {lineno}: side={side} or delay={delay} out of range for side_bits={side_bits}")

        toks = [t for t in re.split(r"[\s,]+", text) if t]
        mnem = toks[0].upper()
        op = arg_hi = arg_lo = 0

        if mnem == "JMP":
            op = 0
            if len(toks) == 2:
                arg_hi, target = 0, toks[1]
            else:
                arg_hi, target = JMP_CONDS[toks[1].upper()], toks[2]
            arg_lo = labels[target] if target in labels else int(target, 0)

        elif mnem == "WAIT":
            op = 1
            kind = toks[1].upper()
            pin = int(toks[3], 0) if len(toks) >= 4 else int(toks[2], 0)
            arg_hi = {"0": 0, "1": 4, "RISE": 1, "FALL": 2}[kind]
            arg_lo = pin & 0x7

        elif mnem == "IN":
            op, arg_hi, arg_lo = 2, 0, int(toks[2], 0) & 0x1F

        elif mnem == "OUT":
            op = 3
            arg_hi = 1 if toks[1].upper() == "PINDIRS" else 0
            arg_lo = int(toks[2], 0) & 0x1F

        elif mnem in ("PULL", "PUSH"):
            op = 4
            is_push = 1 if mnem == "PUSH" else 0
            blk = 0 if (len(toks) > 1 and toks[1].upper() == "NOBLOCK") else 1
            arg_hi = (is_push << 2) | blk

        elif mnem == "MOV":
            op = 5
            dst = toks[1].upper()
            src_raw = toks[2].upper()
            inv = 1 if src_raw.startswith("~") else 0
            src = src_raw[1:] if inv else src_raw
            arg_hi = MOV_REGS[dst]
            arg_lo = (inv << 3) | MOV_REGS[src]

        elif mnem == "SET":
            op = 6
            arg_hi = SET_DSTS[toks[1].upper()]
            arg_lo = int(toks[2], 0) & 0x1F

        elif mnem == "EXT":
            op = 7
            sub = toks[1].upper()
            if sub == "CRC_RESET":
                arg_hi, arg_lo = 0, int(toks[2], 0) & 1
            elif sub == "CRC_CFG":
                poly, rx_en, tx_en = int(toks[2], 0), int(toks[3], 0), int(toks[4], 0)
                arg_hi, arg_lo = 1, ((poly & 3) << 2) | ((rx_en & 1) << 1) | (tx_en & 1)
            elif sub == "STUFF_CFG":
                mode, en = int(toks[2], 0), int(toks[3], 0)
                arg_hi, arg_lo = 2, ((mode & 3) << 1) | (en & 1)
            elif sub == "CRC_LOAD":
                arg_hi, arg_lo = 3, 0
            else:
                raise ValueError(f"Line {lineno}: unknown EXT sub-op {sub}")
        else:
            raise ValueError(f"Line {lineno}: unknown instruction {mnem}")

        side_delay = (side << delay_bits) | delay
        word = (op << 13) | (side_delay << 8) | (arg_hi << 5) | arg_lo
        words.append(word)

    return {
        "words": words,
        "side_bits": side_bits,
        "wrap_bot": wrap_bot,
        "wrap_top": wrap_top,
    }


if __name__ == "__main__":
    for p in sys.argv[1:]:
        res = assemble(Path(p).read_text())
        print(f"=== {p} (side_bits={res['side_bits']}, wrap={res['wrap_bot']}..{res['wrap_top']}) ===")
        for i, w in enumerate(res["words"]):
            print(f"  {i:02d}: 0x{w:04X}")