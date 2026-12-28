.side_bits 0
.wrap_target
    PULL BLOCK               ; Pop payload byte -> OSR
    EXT CRC_RESET 0          ; Clear CRC register
    EXT CRC_CFG 1 0 1        ; Poly=1 (CRC-8), rx_en=0, tx_en=1
    EXT STUFF_CFG 1 1        ; Mode=1 (CAN 5-same), enable=1
    SET X, 7
pay_loop:
    OUT PINS, 1              ; Shift payload bit (auto-CRC + auto-stuff!)
    JMP X--, pay_loop
    EXT CRC_CFG 1 0 0        ; Freeze CRC before transmitting it
    EXT CRC_LOAD             ; Copy computed CRC-8 -> OSR
    SET X, 7
crc_loop:
    OUT PINS, 1              ; Shift computed CRC-8 onto wire!
    JMP X--, crc_loop
    EXT STUFF_CFG 1 0        ; Disable stuffer cleanly
.wrap