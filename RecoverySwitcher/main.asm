MAGIC_ADDR_0    equ     $82*2
MAGIC_ADDR_1    equ     $44a*2
MAGIC_ADDR_2    equ     $3fa7f*2

CMD_UPDATE_ACTIVE_ROM_SLOT      equ     0
CMD_RESTORE_PAGE_TO_SRAM        equ     2

; --- On-screen display settings --------------------------------------------
PLANE           equ     $10000          ; bitplane in Chip RAM. Must be above "End"
                                        ; (code copy) and below the stack ($20000)
PLANE_SIZE      equ     40*200          ; 320x200, 1 bitplane
SHOW_TICKS      equ     100             ; how long the "Active Slot" message stays
                                        ; on screen: 100 * 20ms = 2 s (PAL)

                code

ResetSP:        dc.l    128*1024
ResetPC:        dc.l    $f80000+(Start-ResetSP)

Start:          lea.l   ResetSP(pc),a0  ; $f80000
                lea.l   $bfe001,a1

                ; Set LED and OVL as outputs
                move.b  #3,$200(a1)

                ; Disable overlay (OVL)
                move.b  #2,(a1)

                ; Start CIA-A TOD
                move.b  d0,$800(a1)

                ; Copy code from ROM to Chip RAM
                move.l  a0,a2
                lea.l   0,a3
                move    #((End-ResetSP)/4)-1,d0
.CopyCodeLoop:  move.l  (a2)+,(a3)+
                dbf     d0,.CopyCodeLoop

                ; Start running from RAM
                jmp     (RunInChipRAM-ResetSP)

RunInChipRAM:
                moveq   #50,d0
                bsr.b   WaitVSyncTicks

                ; Check if LMB is pressed
                btst.b  #6,(a1)
                beq.b   ReadKeyboard

BootActive:     move.l  #(CMD_RESTORE_PAGE_TO_SRAM<<14),d0
                bsr.w   ExecCmd         ; (.w: new code made the branch too long for .b)

                move    #1000-1,d0
.Loop:          move.b  (a1),d1
                dbf     d0,.Loop

Reboot:         move.l  4(a0),a0
                cnop    0,4
                reset
                jmp     (a0)

ReadKeyboard:
                move.b  #0,(a1) ; Enable LED

                bsr.w   ShowMenu        ; NEW: show "Select slot / Press 1-7"

                bsr.b   HandshakeKbd

WaitKeyUp:      btst.b  #3,$d00(a1)
                beq.b   WaitKeyUp

                bsr.b   HandshakeKbd

                clr.l   d0
                move.b  $c00(a1),d0
                btst    #0,d0
                beq.b   WaitKeyUp

                not.b   d0
                lsr.b   #1,d0

                tst.b   d0
                beq.b   BootActive
                cmp.b   #7,d0
                bhi.b   BootActive

                move.l  d0,d2           ; NEW: remember the slot number (1..7)

                ; CMD_UPDATE_ACTIVE_ROM_SLOT=0 => next instruction is a NOP
                ;or.l   #(CMD_UPDATE_ACTIVE_ROM_SLOT<<14),d0

                bsr.b   ExecCmd

                move.l  d2,d0           ; NEW: show "Active Slot #n"
                bsr.w   ShowActiveSlot

                moveq   #SHOW_TICKS,d0  ; NEW: was 25 ticks (500 ms), now long
                bsr.b   WaitVSyncTicks  ;      enough to actually read the message

                bsr.w   HideScreen      ; NEW: stop display DMA before reset
                bra.b   Reboot

HandshakeKbd:   bset.b  #6,$e00(a1)
                moveq   #54-1,d0
.Loop:          move.b  (a1),d1
                dbf     d0,.Loop
                bclr.b  #6,$e00(a1)
                rts

WaitVSyncTicks: ; d0 = number of vsync ticks to wait
                move.l  d0,d1
                bsr.b   GetVSyncTicks
                add.l   d0,d1           ; d1 = deadline
.Loop:          bsr.b   GetVSyncTicks
                sub.l   d1,d0           ; d0 = now - deadline
                btst    #23,d0
                bne.b   .Loop
                rts

ExecCmd:        ; cmd + arg in d0.l
                lsl.l   #1,d0           ; turn byte address into word address
                move    MAGIC_ADDR_0(a0),d1
                move    MAGIC_ADDR_1(a0),d1
                move.l  #MAGIC_ADDR_2,d1
                move    (a0,d1.l),d1
                move    (a0,d0.l),d1
                rts

GetVSyncTicks:  clr.l   d0
                move.b  $a00(a1),d0
                lsl     #8,d0
                move.b  $900(a1),d0
                lsl.l   #8,d0
                move.b  $800(a1),d0
                rts

;==============================================================================
; On-screen display
;
; The OS is not running, so the custom chips are programmed directly:
; 1 bitplane, 320x200 lores, a tiny Copper list that reloads the bitplane
; pointer every frame, and a built-in 8x8 font drawn at 2x size.
;
; All routines below preserve ALL registers (so a0/a1 and d0 are safe).
;==============================================================================

; Menu shown while LMB is held, waiting for a key
ShowMenu:       movem.l d0/a3-a4,-(sp)
                bsr.w   InitScreen
                lea.l   TxtSelect(pc),a3
                lea.l   PLANE+(72*40)+8,a4      ; scanline 72, byte column 8
                bsr.w   DrawString
                lea.l   TxtPress(pc),a3
                lea.l   PLANE+(104*40)+10,a4    ; scanline 104, byte column 10
                bsr.w   DrawString
                movem.l (sp)+,d0/a3-a4
                rts

; d0.l = slot number 1..7 -> shows "Active Slot #n"
ShowActiveSlot: movem.l d0/a3-a4,-(sp)
                add.b   #'0',d0
                lea.l   TxtDigit(pc),a3
                move.b  d0,(a3)                 ; patch the digit into the string
                bsr.w   ClearPlane
                lea.l   TxtActive(pc),a3
                lea.l   PLANE+(92*40)+6,a4      ; scanline 92, byte column 6
                bsr.w   DrawString
                movem.l (sp)+,d0/a3-a4
                rts

; Turn off all display/Copper/Blitter DMA before the soft reset
HideScreen:     move.w  #$7fff,$dff096
                rts

ClearPlane:     movem.l d0/a2,-(sp)
                lea.l   PLANE,a2
                move.w  #(PLANE_SIZE/4)-1,d0
.Loop:          clr.l   (a2)+
                dbf     d0,.Loop
                movem.l (sp)+,d0/a2
                rts

InitScreen:     movem.l d0/a2,-(sp)
                lea.l   $dff000,a2
                move.w  #$7fff,$9a(a2)          ; INTENA: all interrupts off
                move.w  #$7fff,$96(a2)          ; DMACON: all DMA off (no sprites!)

                bsr.w   ClearPlane

                move.w  #$1200,$100(a2)         ; BPLCON0: 1 bitplane, colour burst on
                move.w  #0,$102(a2)             ; BPLCON1
                move.w  #0,$104(a2)             ; BPLCON2
                move.w  #0,$108(a2)             ; BPL1MOD
                move.w  #0,$10a(a2)             ; BPL2MOD
                move.w  #$2c81,$8e(a2)          ; DIWSTRT
                move.w  #$f4c1,$90(a2)          ; DIWSTOP (200 lines, PAL+NTSC safe)
                move.w  #$0038,$92(a2)          ; DDFSTRT
                move.w  #$00d0,$94(a2)          ; DDFSTOP
                move.w  #$0238,$180(a2)         ; COLOR00: background (blue-grey)
                move.w  #$0fff,$182(a2)         ; COLOR01: text (white)

                move.l  #CopperList-ResetSP,$80(a2) ; COP1LC
                move.w  d0,$88(a2)              ; COPJMP1 strobe (value ignored)
                move.w  #$8380,$96(a2)          ; DMACON: SET+DMAEN+BPLEN+COPEN

                movem.l (sp)+,d0/a2
                rts

; a3 = zero-terminated string, a4 = bitplane address of the first character.
; Glyphs are 8x8, drawn at 2x => each character is 16x16 pixels (2 bytes wide).
DrawString:     movem.l d2-d6/a2-a5,-(sp)
.NextChar:      moveq   #0,d2
                move.b  (a3)+,d2
                beq.b   .Done

                ; find the glyph index of the character in FontMap
                lea.l   FontMap(pc),a2
                moveq   #0,d3
.Find:          move.b  (a2)+,d4
                beq.b   .Unknown
                cmp.b   d4,d2
                beq.b   .Found
                addq    #1,d3
                bra.b   .Find
.Unknown:       moveq   #0,d3                   ; unknown char => space
.Found:         lsl     #3,d3                   ; 8 bytes per glyph
                lea.l   FontData(pc),a2
                adda.w  d3,a2                   ; a2 = glyph bitmap

                move.l  a4,a5                   ; a5 = destination of this char
                moveq   #8-1,d5                 ; 8 glyph rows
.Row:           move.b  (a2)+,d2
                moveq   #0,d4
                moveq   #8-1,d3
.Bit:           add.b   d2,d2                   ; MSB -> carry
                scs     d6
                and.w   #3,d6                   ; each pixel becomes 2 pixels
                lsl.w   #2,d4
                or.w    d6,d4
                dbf     d3,.Bit
                move.w  d4,(a5)                 ; each row is drawn on 2 scanlines
                move.w  d4,40(a5)
                lea.l   80(a5),a5
                dbf     d5,.Row

                addq.l  #2,a4                   ; next character cell
                bra.b   .NextChar
.Done:          movem.l (sp)+,d2-d6/a2-a5
                rts

;------------------------------------------------------------------------------
; Texts (the digit in TxtDigit is patched at run time; the code runs from RAM)
;------------------------------------------------------------------------------
TxtSelect:      dc.b    "Select slot",0
TxtPress:       dc.b    "Press 1-7",0
TxtActive:      dc.b    "Active Slot #"
TxtDigit:       dc.b    "0",0

; Characters available in the font, in the same order as FontData glyphs.
; If you add text with new letters, add the character here AND its glyph below.
FontMap:        dc.b    " #-0123456789APSceilorstv",0

                cnop    0,4

; Copper list: reload bitplane pointer at every frame, then end.
CopperList:     dc.w    $00e0,PLANE>>16         ; BPL1PTH
                dc.w    $00e2,PLANE&$ffff       ; BPL1PTL
                dc.w    $ffff,$fffe             ; end of list

; 8x8 font, one byte per row, MSB = leftmost pixel
FontData:
                dc.b    %00000000,%00000000,%00000000,%00000000 ; ' '
                dc.b    %00000000,%00000000,%00000000,%00000000
                dc.b    %00100100,%00100100,%11111110,%00100100 ; '#'
                dc.b    %00100100,%11111110,%00100100,%00100100
                dc.b    %00000000,%00000000,%00000000,%01111100 ; '-'
                dc.b    %00000000,%00000000,%00000000,%00000000
                dc.b    %00111000,%01000100,%01001100,%01010100 ; '0'
                dc.b    %01100100,%01000100,%00111000,%00000000
                dc.b    %00010000,%00110000,%00010000,%00010000 ; '1'
                dc.b    %00010000,%00010000,%00111000,%00000000
                dc.b    %00111000,%01000100,%00000100,%00001000 ; '2'
                dc.b    %00010000,%00100000,%01111100,%00000000
                dc.b    %00111000,%01000100,%00000100,%00011000 ; '3'
                dc.b    %00000100,%01000100,%00111000,%00000000
                dc.b    %00001000,%00011000,%00101000,%01001000 ; '4'
                dc.b    %01111100,%00001000,%00001000,%00000000
                dc.b    %01111100,%01000000,%01111000,%00000100 ; '5'
                dc.b    %00000100,%01000100,%00111000,%00000000
                dc.b    %00011000,%00100000,%01000000,%01111000 ; '6'
                dc.b    %01000100,%01000100,%00111000,%00000000
                dc.b    %01111100,%00000100,%00001000,%00010000 ; '7'
                dc.b    %00100000,%00100000,%00100000,%00000000
                dc.b    %00111000,%01000100,%01000100,%00111000 ; '8'
                dc.b    %01000100,%01000100,%00111000,%00000000
                dc.b    %00111000,%01000100,%01000100,%00111100 ; '9'
                dc.b    %00000100,%00001000,%00110000,%00000000
                dc.b    %00111000,%01000100,%01000100,%01111100 ; 'A'
                dc.b    %01000100,%01000100,%01000100,%00000000
                dc.b    %01111000,%01000100,%01000100,%01111000 ; 'P'
                dc.b    %01000000,%01000000,%01000000,%00000000
                dc.b    %00111100,%01000000,%01000000,%00111000 ; 'S'
                dc.b    %00000100,%00000100,%01111000,%00000000
                dc.b    %00000000,%00000000,%00111000,%01000100 ; 'c'
                dc.b    %01000000,%01000100,%00111000,%00000000
                dc.b    %00000000,%00000000,%00111000,%01000100 ; 'e'
                dc.b    %01111100,%01000000,%00111000,%00000000
                dc.b    %00010000,%00000000,%00110000,%00010000 ; 'i'
                dc.b    %00010000,%00010000,%00111000,%00000000
                dc.b    %00110000,%00010000,%00010000,%00010000 ; 'l'
                dc.b    %00010000,%00010000,%00111000,%00000000
                dc.b    %00000000,%00000000,%00111000,%01000100 ; 'o'
                dc.b    %01000100,%01000100,%00111000,%00000000
                dc.b    %00000000,%00000000,%01011000,%01100100 ; 'r'
                dc.b    %01000000,%01000000,%01000000,%00000000
                dc.b    %00000000,%00000000,%00111100,%01000000 ; 's'
                dc.b    %00111000,%00000100,%01111000,%00000000
                dc.b    %00100000,%00100000,%01111000,%00100000 ; 't'
                dc.b    %00100000,%00100100,%00011000,%00000000
                dc.b    %00000000,%00000000,%01000100,%01000100 ; 'v'
                dc.b    %01000100,%00101000,%00010000,%00000000

                cnop    0,4
End:
