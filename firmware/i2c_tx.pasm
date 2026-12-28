.side_bits 1
.wrap_target
    PULL BLOCK        SIDE 1     ; Idle SCL=1
    MOV OSR, ~OSR     SIDE 1     ; Invert so 0->OE=1 (drive low), 1->OE=0 (float high)
    SET X, 7          SIDE 1     ; 8 data bits
bitloop:
    OUT PINDIRS, 1    SIDE 0 [2] ; SCL=0, update open-drain SDA
    JMP X--, bitloop  SIDE 1 [2] ; SCL=1, hold data valid
    SET PINDIRS, 0    SIDE 0 [2] ; Release SDA for slave ACK
    IN PINS, 1        SIDE 1 [2] ; Sample ACK bit on SCL=1
    PUSH BLOCK        SIDE 0     ; Push ACK to RX FIFO
.wrap