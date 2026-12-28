.side_bits 0
.wrap_target
    SET PINS, 1          ; Idle HIGH
    PULL BLOCK           ; Pop byte from TX FIFO -> OSR
    SET X, 7             ; 8 data bits
    SET PINS, 0 [7]      ; Start bit = 8 ticks
bitloop:
    OUT PINS, 1 [6]      ; Shift 1 bit -> PIO0 (7 ticks)
    JMP X--, bitloop     ; +1 tick = 8 ticks/bit
    SET PINS, 1 [7]      ; Stop bit = 8 ticks
.wrap