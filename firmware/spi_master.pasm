.side_bits 2
.wrap_target
    PULL BLOCK        SIDE 2     ; CS_N=1 (idle), SCK=0
    SET X, 7          SIDE 2     ; 8 bits per byte
bitloop:
    OUT PINS, 1       SIDE 0 [1] ; CS_N=0, SCK=0, drive MOSI (2 ticks)
    IN PINS, 1        SIDE 1     ; CS_N=0, SCK=1, sample MISO (1 tick)
    JMP X--, bitloop  SIDE 1     ; CS_N=0, SCK=1 (+1 tick = 50% duty!)
    PUSH BLOCK        SIDE 2     ; CS_N=1, push received MISO byte to RX FIFO
.wrap