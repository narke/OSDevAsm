; Public domain, 2017 Konstantin Tcholokachvili

;                                           ----------------------------------
;                                                          Multiboot constants
;=============================================================================
[bits 32]

; Setting up the Multiboot header - see GRUB docs for details
MBALIGN     equ 1<<0              ; align loaded modules on page boundaries
MEMINFO     equ 1<<1              ; provide memory map
FLAGS       equ MBALIGN | MEMINFO ; this is the Multiboot 'flag' field
MAGIC       equ 0x1BADB002        ; 'magic number' lets bootloader find the header
CHECKSUM    equ -(MAGIC + FLAGS)  ; checksum required to prove that we are multiboot
STACK_SIZE      equ 0x2000        ; stack size is 8 KiBA
STACK_POOL_N    equ 16

;                                           ----------------------------------
;                                                        Misc Kernel Constants
;=============================================================================

; Programmable Interrupt Register
PIT_CHANNEL_0        equ 0x40	; Raise an IRQ periodically
PIT_CONTROL_REGISTER equ 0x43
PIT_MAX_FREQUENCY    equ 0x1234DD
TIMER_INTERRUPT      equ 0x20

TASK_COUNT           equ 8
TASK_UNUSED          equ 0
TASK_READY           equ 1
TASK_RUNNING         equ 2
TASK_BLOCKED         equ 3
TASK_STATE           equ 0	; dword: 0=unused, 1=ready, 2=running, 3=blocked
TASK_ESP             equ 4	; saved kernel ESP
TASK_STACK_BASE      equ 8
TASK_WAITQUEUE_NEXT_NEXT         equ 12	; next waiter PCB, or 0
TASK_SIZE            equ 32	; PCB size

MUTEX_LOCKED         equ 0	; 0 = free, 1 = held
MUTEX_WAITQUEUE      equ 4	; waitqueue head PCB, or 0

;                                           -----------------------------------
;                                                                     MULTIBOOT
;==============================================================================
section .multiboot

; The multiboot header must come first.

; Multiboot header must be aligned on a 4-byte boundary
align 4

multiboot_header:
dd MAGIC
dd FLAGS
dd -(MAGIC + FLAGS)

;                                           ----------------------------------
;                                                                          BSS
;=============================================================================
section .bss nobits align=4
; Reserve initial kernel stack space
stack:          resb STACK_SIZE ; reserve 8 KiB stack
multiboot_info: resd 1          ; we will use this in kernel's main
magic:          resd 1          ; we will use this in kernel's main

alignb 4096			; page_directory must be aligned
				; reserve uninitialized space
page_directory:	resb 4096	; 4 KiB

alignb 16
tasks:		resb TASK_SIZE  * TASK_COUNT

alignb 4096
stack_pool: resb STACK_SIZE * STACK_POOL_N

;-----------------------------------------------------------------------------
;                                                                         DATA
;=============================================================================
section .data

global stack_bottom
stack_bottom:
    dd stack
stack_top:

stack_free_list:
    dd 0	; head pointer

current_task:
    dd 0

task_a_pcb:
    dd 0

task_b_pcb:
    dd 0

keyboard_wait_queue:
    dd 0	; waitqueue head PCB pointer

; Pointer to the Global Descriptor Table
align 8
gdtr:
    dw gdt_end-gdt-1
    dd gdt

; Global Descriptor Table
gdt:
    dd 0x00000000, 0x00000000 ; null
    dd 0x0000FFFF, 0x00CF9A00 ; code
    dd 0x0000FFFF, 0x00CF9200 ; data

gdt_end:

; Interrupts Descriptor Table
align 8
idtr:
    dw idt_end-idt-1
    dd idt

idt:
    times 256 dd 0x00000000, 0x00000000

idt_end:

; lock word: 0 = free, 1 = held
stack_lock:
    dd 0

vga_lock:
    dd 0

task_lock:
    dd 0

console_mutex:
    dd 0	; MUTEX_LOCKED
    dd 0	; MUTEX_WAITQUEUE

VGA_MEMORY: dd 0xb8000
VGA_COLUMN: db 0
VGA_ROW:    db 0

keymap:
    times 2 db 0
    db '1', '2', '3','4','5','6','7','8','9','0','-','^'
    times 2 db 0
    db 'q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p', '@'
    times 3 db 0
    db 'a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', ';', ':'
    times 3 db 0
    db 'z', 'x', 'c', 'v', 'b', 'n', 'm', ',', '.', '/'
    times 7 db 0
    db ' '

;                                           ----------------------------------
;                                                                         CODE
;=============================================================================
section .text

; Setup the multiboot
global multiboot_entry
multiboot_entry:
    mov esp, stack + STACK_SIZE ; set up the stack
    mov [magic], ebx            ; multiboot magic number
    mov [multiboot_info], eax   ; multiboot data structure

    cli                         ; disable interrupts

; Setup GDT and update the segment registers.
    mov ecx, gdtr
    lgdt [ecx]

; Prepare for protected mode
    mov eax, cr0
    or  al, 1                   ; set 'Protection Enable' bit
    mov cr0, eax                ; in CR0 to enable protected mode
    jmp 0x08:protected_mode     ; code segment

protected_mode:
    mov ecx, 0x10               ; data segment
    mov ds, cx                  ; load ds, es, fs, gs, ss segments
    mov es, cx
    mov fs, cx
    mov gs, cx
    mov ss, cx
    mov esp, stack + STACK_SIZE
    xor ecx, ecx

    call initialization

;                                           ----------------------------------
;                                                              System routines
;=============================================================================
set_cursor:
    pushf
    push eax
    push ebx
    push ecx
    push edx

    ; uint16_t position = (row * 80) + col;
    ; AX will contain 'position'
    mov ax, bx
    and ax, 0x0ff		; set AX to 'row'
    mov cl, 80
    mul cl			; row * 80

    mov cx, bx
    shr cx, 8			; set CX to 'col'
    add ax, cx			; + col
    mov cx, ax			; store 'position' in CX

    ;cursor LOW port to vga INDEX register
    mov al, 0x0f
    mov dx, 0x3d4		; VGA port 3D4h
    out dx, al

    mov ax, cx			; restore 'postion' back to AX
    mov dx, 0x3d5		; VGA port 3D5h
    out dx, al			; send to VGA hardware

    ;cursor HIGH port to vga INDEX register
    mov al, 0x0e
    mov dx, 0x3d4		; VGA port 3D4h
    out dx, al

    mov ax, cx			; restore 'position' back to AX
    shr ax, 8			; get high byte in 'position'
    mov dx, 0x3d5		; VGA port 3D5h
    out dx, al			; send to VGA hardware

    pop edx
    pop ecx
    pop ebx
    pop eax
    popf

    ret

update_xy:
    mov byte [VGA_COLUMN], 0
    inc byte [VGA_ROW]
    ret

; Args:
;     al: character
display_symbol:
    push eax
    push ebx
    push ecx

    mov ebx, vga_lock
    call spin_lock_irq
    mov ecx, eax		; saved EFLAGS

    mov eax, [esp + 8]		; restore character / attribute
    mov ebx, [VGA_MEMORY]
    mov byte [ebx], al		; Display character
    mov byte [ebx+1], ah	; VGA attributes
    add word [VGA_MEMORY], 2

    cmp byte [VGA_COLUMN], 79	; 80 columns (0-79)
    je .wrap
    inc byte [VGA_COLUMN]
    jmp .cursor
.wrap:
    call update_xy
.cursor:
    mov byte bl, [VGA_ROW]
    mov byte bh, [VGA_COLUMN]
    call set_cursor

    mov eax, ecx
    mov ebx, vga_lock
    call spin_unlock_irq

    pop ecx
    pop ebx
    pop eax
    ret

keyboard_handler:
    ; Send EOI
    mov al, 0x20
    out 0x20, al

    ; Read keyboard status port
    in al, 0x64
    test al, 0x01
    jz .no_data
    ; Get the keycode from keyboard's data port
    xor eax, eax
    in byte al, 0x60
    cmp al, 0
    jl .no_data

    mov byte al, [keymap + eax] ; keymap -> character
    call display_symbol
    mov esi, keyboard_wait_queue
    call wait_queue_wake
.no_data:
    iretd

pit_interrupt:
    pusha
    mov ebx, task_lock
    call spin_lock              ; IF already clear in the ISR

    mov ebx, [current_task]
    test ebx, ebx
    jz .pick
    mov [ebx + TASK_ESP], esp
    cmp dword [ebx + TASK_STATE], TASK_BLOCKED
    je .pick
    mov dword [ebx + TASK_STATE], TASK_READY
.pick:
    ; Round-robin from the slot after current; skip unused/blocked.
    xor ecx, ecx
    test ebx, ebx
    jz .scan_init
    mov ecx, ebx
    sub ecx, tasks
    shr ecx, 5                  ; TASK_SIZE == 32
.scan_init:
    mov edx, TASK_COUNT
.scan:
    inc ecx
    cmp ecx, TASK_COUNT
    jl .nowrap
    xor ecx, ecx
.nowrap:
    mov eax, ecx
    imul eax, TASK_SIZE
    add eax, tasks
    cmp dword [eax + TASK_STATE], TASK_READY
    je .found
    cmp dword [eax + TASK_STATE], TASK_RUNNING
    je .found
    dec edx
    jnz .scan
    ; No runnable task: stay on current (blocked hlt loop continues).
    mov eax, [current_task]
    test eax, eax
    jz .unlock
    jmp .resume
.found:
    mov [current_task], eax
    mov dword [eax + TASK_STATE], TASK_RUNNING
.resume:
    push eax
    mov ebx, task_lock
    call spin_unlock
    pop eax
    mov esp, [eax + TASK_ESP]
    jmp .eoi
.unlock:
    mov ebx, task_lock
    call spin_unlock

.eoi:
    ; Send EOI
    mov al, 0x20
    out 0x20, al

    popa
    iretd

pit_interrupt_setup:
    mov ecx, pit_interrupt
    and ecx, 0x0000ffff
    or  ecx, 0x00080000
    mov [idt + 32 * 8], ecx

    mov ecx, pit_interrupt
    and ecx, 0xffff0000
    or  ecx, 0x00008e00
    mov [idt + 32 * 8 + 4], ecx
    ret

keyboard_interrupt_setup:
    mov ecx, keyboard_handler
    and ecx, 0x0000ffff       ; bits 0..15  (offset low)
    or  ecx, 0x00080000       ; bits 16..31 (segment selector) <- 8
    mov [idt + 33 * 8], ecx   ; set low32

    mov ecx, keyboard_handler
    and ecx, 0xffff0000       ; bits 48..63 (offset high)
    or  ecx, 0x00008e00       ; bits 32..39 (unused)      <- 00000000
			      ; bits 40..43 (gate type)   <- 1110
			      ; bits 44 (storage segment) <- 0
			      ; bits 45, 46 (dpl)         <- 00
			      ; bits 47 (present)         <- 1
			      ; Result: 0b1000111000000000 = 0x8e00

    mov [idt + 33 * 8 + 4], ecx ; Set high32 into IDT array
    ret

idt_setup:                  ; Setup IDT
    mov ecx, idtr
    lidt [ecx]
    ret

; Setup PIC
pic_setup:
    ; Remap the PIC so that IRQs start at 32
    mov al, 0x11
    out 0x20, al            ; 0x20 is for PIC master command
    out 0xa0, al            ; 0xa0 is for PIC slave command

    mov al, 0x20
    out 0x21, al
    mov al, 0x28
    out 0xa1, al

    mov al, 0x0
    out 0x21, al
    mov al, 0x0
    out 0xa1, al

    mov al, 0x1
    out 0x21, al
    out 0xa1, al

    mov al, 0xff
    out 0x21, al
    mov al, 0xff
    out 0xa1, al
    ret

pit_generate_frequency:
    mov al, 0b00110100
    out PIT_CONTROL_REGISTER, al
    ret

pit_set_frequency:
    push eax
    mov ax, PIT_MAX_FREQUENCY / 100 ; 100 Hz
    out PIT_CHANNEL_0, al
    mov al, ah
    out PIT_CHANNEL_0, al
    pop eax
    ret

enable_interrupts:
    ; Enable IRQ1 (keyboard, bit 1) IRQ0 (PIT, bit 0)
    ; 0xfc = 11111100
    mov al, 0xfc
    out 0x21, al
    ret

paging_setup:
    ; Clear page directory
    mov edi, page_directory
    xor eax, eax
    mov ecx, 1024
    rep stosd

    ; PD[0]: identity-map 0..4MiB as one 4MiB page
    ; Present | R/W | Page Size (PSE)
    mov dword [page_directory], 0x00000083   ; phys=0, PS=1, RW=1, P=1

    ; Enable PSE (4 MiB pages) in CR4
    mov eax, cr4
    or  eax, 0x10		; CR4.PSE
    mov cr4, eax

    ; Point CR3 at the page directory (physical address)
    mov eax, page_directory
    mov cr3, eax

    ; Enable paging
    mov eax, cr0
    or  eax, 0x80000000		; CR0.PG
    mov cr0, eax
    ret

stack_pool_init:
    mov eax, stack_pool
    mov ecx, STACK_POOL_N
    mov dword [stack_free_list], eax
.link:
    dec ecx
    jz .last
    mov edx, eax
    add edx, STACK_SIZE
    mov [eax], edx		; block->next = next block
    mov eax, edx
    jmp .link
.last:
    mov dword [eax], 0		; last->next = NULL
    ret

; out: eax = stack base, or 0
stack_alloc:
    push ebx
    push ecx
    push edx

    mov ebx, stack_lock
    call spin_lock_irq
    mov ecx, eax		; saved EFLAGS

    mov eax, [stack_free_list]
    test eax, eax
    jz .oom
    mov edx, [eax]		; next
    mov [stack_free_list], edx
    jmp .unlock
.oom:
    xor eax, eax
.unlock:
    mov edx, eax		; keep result
    mov eax, ecx
    mov ebx, stack_lock
    call spin_unlock_irq
    mov eax, edx

    pop edx
    pop ecx
    pop ebx
    ret

; in: eax: stack base from stack_alloc
stack_free:
    push eax
    push ebx
    push ecx
    push edx

    mov ebx, stack_lock
    call spin_lock_irq
    mov ecx, eax		; saved EFLAGS

    mov eax, [esp + 12]		; stack base
    mov edx, [stack_free_list]
    mov [eax], edx		; block->next = head
    mov [stack_free_list], eax

    mov eax, ecx
    mov ebx, stack_lock
    call spin_unlock_irq

    pop edx
    pop ecx
    pop ebx
    pop eax
    ret

; out: eax = task index, or -1
task_alloc_slot:
    push ebx
    push ecx
    push edx

    mov ebx, task_lock
    call spin_lock_irq
    mov edx, eax		; saved EFLAGS

    xor ecx, ecx
.find:
    cmp ecx, TASK_COUNT
    jge .none
    mov eax, ecx
    imul eax, TASK_SIZE
    add eax, tasks
    cmp dword [eax + TASK_STATE], 0
    je .found
    inc ecx
    jmp .find
.none:
    mov ecx, -1
    jmp .unlock
.found:
    ; Reserve the slot so a concurrent alloc cannot take it.
    mov dword [eax + TASK_STATE], TASK_BLOCKED
.unlock:
    mov eax, edx
    mov ebx, task_lock
    call spin_unlock_irq
    mov eax, ecx

    pop edx
    pop ecx
    pop ebx
    ret

; in: eax = task index
task_free:
    push eax
    push ebx
    push ecx

    mov ebx, task_lock
    call spin_lock_irq
    mov ecx, eax		; saved EFLAGS

    mov eax, [esp + 8]
    imul eax, TASK_SIZE
    add eax, tasks
    mov dword [eax + TASK_STATE], 0

    mov eax, ecx
    mov ebx, task_lock
    call spin_unlock_irq

    pop ecx
    pop ebx
    pop eax
    ret

; in:  eax = task index, esi = entry EIP
; out: eax = 0, or -1
task_init:
    push eax
    push esi
    push ebx
    push ecx

    mov ebx, task_lock
    call spin_lock_irq
    mov ecx, eax		; saved EFLAGS

    call stack_alloc		; task_lock then stack_lock
    test eax, eax
    jz .oom

    mov ebx, [esp + 12]
    imul ebx, TASK_SIZE
    add ebx, tasks

    mov dword [ebx + TASK_STATE], TASK_READY
    mov dword [ebx + TASK_WAITQUEUE_NEXT_NEXT], 0
    mov [ebx + TASK_STACK_BASE], eax

    mov edi, eax
    add edi, STACK_SIZE

    ; Interrupt frame for popa + iretd (preemptive)
    sub edi, 4
    mov dword [edi], 0x202      ; EFLAGS (IF=1)
    sub edi, 4
    mov dword [edi], 0x08       ; CS
    sub edi, 4
    mov edx, [esp + 8]
    mov dword [edi], edx        ; EIP

    ; Fake pusha image (8 dwords)
    sub edi, 4
    mov dword [edi], 0          ; EDI
    sub edi, 4
    mov dword [edi], 0          ; ESI
    sub edi, 4
    mov dword [edi], 0          ; EBP
    sub edi, 4
    mov dword [edi], 0          ; ESP (dummy)
    sub edi, 4
    mov dword [edi], 0          ; EBX
    sub edi, 4
    mov dword [edi], 0          ; EDX
    sub edi, 4
    mov dword [edi], 0          ; ECX
    sub edi, 4
    mov dword [edi], 0          ; EAX

    mov [ebx + TASK_ESP], edi

    mov eax, ecx
    mov ebx, task_lock
    call spin_unlock_irq

    pop ecx
    pop ebx
    pop esi
    pop eax
    xor eax, eax
    ret
.oom:
    mov eax, ecx
    mov ebx, task_lock
    call spin_unlock_irq

    pop ecx
    pop ebx
    pop esi
    pop eax
    mov eax, -1
    ret

; in:  esi = entry EIP
; out: eax = task index, or -1
task_create:
    call task_alloc_slot
    cmp eax, -1
    je .fail
    push eax
    call task_init
    cmp eax, -1
    je .fail_init
    pop eax
    ret
.fail_init:
    pop eax
    call task_free
    mov eax, -1
.fail:
    ret

task_a:
    mov esi, keyboard_wait_queue
    call wait_queue_sleep
    mov ebx, console_mutex
    call mutex_lock
    mov al, 'A'
    mov ah, 0x0C
    call display_symbol
    mov ebx, console_mutex
    call mutex_unlock
    jmp task_a

task_b:
    mov ebx, console_mutex
    call mutex_lock
    mov al, 'B'
    mov ah, 0x0A
    call display_symbol
    mov ebx, console_mutex
    call mutex_unlock
    jmp task_b

; in: eax = task index
task_destroy:
    push eax
    push ebx
    push ecx

    mov ebx, task_lock
    call spin_lock_irq
    mov ecx, eax		; saved EFLAGS

    mov eax, [esp + 8]
    imul eax, TASK_SIZE
    add eax, tasks

    push eax
    mov eax, [eax + TASK_STACK_BASE]
    call stack_free		; task_lock then stack_lock
    pop eax

    mov dword [eax + TASK_STATE], 0

    mov eax, ecx
    mov ebx, task_lock
    call spin_unlock_irq

    pop ecx
    pop ebx
    pop eax
    ret

; out: eax = 0, or -1
init_tasks:
    mov edi, tasks
    xor eax, eax
    mov ecx, (TASK_SIZE * TASK_COUNT) / 4
    rep stosd

    mov dword [current_task], 0
    mov dword [task_a_pcb], 0
    mov dword [task_b_pcb], 0

    mov esi, task_a
    call task_create
    cmp eax, -1
    je .fail
    imul eax, TASK_SIZE
    add eax, tasks
    mov [task_a_pcb], eax

    mov esi, task_b
    call task_create
    cmp eax, -1
    je .fail
    imul eax, TASK_SIZE
    add eax, tasks
    mov [task_b_pcb], eax

    xor eax, eax
    ret
.fail:
    mov eax, -1
    ret

; in: esi = waitqueue address
wait_queue_sleep:
    push ebx
    pushf
    cli
    mov ebx, [current_task]
    mov dword [ebx + TASK_STATE], TASK_BLOCKED
    mov eax, [esi]                  ; old head
    mov [ebx + TASK_WAITQUEUE_NEXT_NEXT], eax
    mov [esi], ebx                  ; new head
    popf                            ; sleep with IRQs enabled
.wait:
    hlt
    cmp dword [ebx + TASK_STATE], TASK_BLOCKED
    je .wait
    pop ebx
    ret

; in: esi = waitqueue address
; wakes every waiter
wait_queue_wake:
    push ebx
    push edx
    pushf
    cli
    mov ebx, [esi]
    mov dword [esi], 0
.loop:
    test ebx, ebx
    jz .done
    mov edx, [ebx + TASK_WAITQUEUE_NEXT_NEXT]
    mov dword [ebx + TASK_WAITQUEUE_NEXT_NEXT], 0
    mov dword [ebx + TASK_STATE], TASK_READY
    mov ebx, edx
    jmp .loop
.done:
    popf
    pop edx
    pop ebx
    ret

; in: esi = waitqueue address
; wakes one waiter
wait_queue_wake_one:
    push ebx
    pushf
    cli
    mov ebx, [esi]
    test ebx, ebx
    jz .done
    mov eax, [ebx + TASK_WAITQUEUE_NEXT_NEXT]
    mov [esi], eax
    mov dword [ebx + TASK_WAITQUEUE_NEXT_NEXT], 0
    mov dword [ebx + TASK_STATE], TASK_READY
.done:
    popf
    pop ebx
    ret

; in: ebx = address of lock dword
spin_lock:
.retry:
    mov eax, 1
    xchg eax, [ebx]     ; atomic: eax gets old value, lock becomes 1
    test eax, eax
    jz .got             ; old value was 0: we own it
.spin:
    pause               ; hint: this is a spin-wait
    cmp dword [ebx], 0
    jne .spin           ; wait until it looks free, then try again
    jmp .retry
.got:
    ret

; in: ebx = address of lock dword
spin_unlock:
    mov dword [ebx], 0  ; release; x86 stores are ordered enough here
    ret

; in:  ebx = lock address
; out: eax = saved EFLAGS (pass this back to spin_unlock_irq)
spin_lock_irq:
    pushf
    pop eax
    cli
    push eax
    call spin_lock
    pop eax
    ret

; in: ebx = lock address
;     eax = EFLAGS from spin_lock_irq
spin_unlock_irq:
    push eax
    call spin_unlock
    pop eax
    push eax
    popf
    ret

; in: ebx = mutex address
mutex_lock:
    push ebx
    push edx
    pushf
    cli

.retry:
    mov eax, 1
    xchg eax, [ebx + MUTEX_LOCKED]
    test eax, eax
    jz .got

    ; Held: enqueue current task and sleep. IRQs stay off until blocked.
    mov edx, [current_task]
    mov dword [edx + TASK_STATE], TASK_BLOCKED
    mov eax, [ebx + MUTEX_WAITQUEUE]
    mov [edx + TASK_WAITQUEUE_NEXT_NEXT], eax
    mov [ebx + MUTEX_WAITQUEUE], edx

    sti
.wait:
    hlt
    cmp dword [edx + TASK_STATE], TASK_BLOCKED
    je .wait

    cli
    jmp .retry

.got:
    popf
    pop edx
    pop ebx
    ret

; in: ebx = mutex address
mutex_unlock:
    push ebx
    push esi
    pushf
    cli

    mov dword [ebx + MUTEX_LOCKED], 0
    lea esi, [ebx + MUTEX_WAITQUEUE]
    call wait_queue_wake_one

    popf
    pop esi
    pop ebx
    ret

initialization:
    call pic_setup
    call idt_setup
    call keyboard_interrupt_setup
    call pit_generate_frequency
    call pit_set_frequency
    call pit_interrupt_setup

    call enable_interrupts
    call paging_setup
    call stack_pool_init
    call init_tasks
    cmp eax, -1
    je .fail

    ; First dispatch into task A (IF enabled via EFLAGS on iretd)
    mov eax, [task_a_pcb]
    mov [current_task], eax
    mov esp, [eax + TASK_ESP]
    popa
    iretd

.hang:
    hlt
    jmp .hang

.fail:
    jmp .hang
