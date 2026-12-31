# The system layer of --target macos-x86_64: what the x86-64 emitter's code needs of `libSystem`.
#
# This is the source of selfhost/backend/macho_x64_layer.yx, which holds the assembled bytes: after a change here run
# `python3 scripts/gen_macos_x64.py` (it needs a GNU assembler; building Yerux does not).
#
# The image is loaded at fixed addresses, so nothing here has relocations: the generator defines `got_NAME` (the slot
# dyld fills with the address of `_NAME`), MAIN_TLS, BUCKETS and GUARD_STACK as constants.
#
# layer_syscall takes a Linux x86-64 system call as the `syscall` instruction would (number in rax, arguments in rdi,
# rsi, rdx, r10, r8, r9), keeps every register but rax, rcx and r11, and answers -errno with Linux numbers.
.intel_syntax noprefix
.text

.macro libc name
  call qword ptr [got_\name]
.endm
# a variadic function: al says how many vector registers carry arguments
.macro variadic name
  xor eax, eax
  call qword ptr [got_\name]
.endm
.macro case number, label
  cmp rax, \number
  je \label
.endm

# ---------------------------------------------------------------- start

# Called first in `main(argc, argv, envp)`: leaves rsp at the block Linux starts a program with (argc, the arguments,
# 0, the variables, 0), prepares the futex buckets and installs the stack overflow handler. Returns by a jump.
.globl layer_start
layer_start:
  pop rbx                       # the return address
  mov r12, rdi                  # argc
  mov r13, rsi                  # argv
  mov r14, rdx                  # envp
  xor ecx, ecx
1:
  cmp qword ptr [r14 + rcx * 8], 0
  je 2f
  inc rcx
  jmp 1b
2:
  lea rax, [r12 + rcx + 3]      # argc word, the arguments, two ends
  shl rax, 3
  sub rsp, rax
  and rsp, -16
  mov [rsp], r12
  lea rdi, [rsp + 8]
  mov rsi, r13
  lea rcx, [r12 + 1]
  rep movsq
  mov rsi, r14
3:
  lodsq
  stosq
  test rax, rax
  jne 3b
  mov r13, rsp                  # the block; libSystem keeps r13
  # the futex buckets: a mutex at 0 and a condition variable at 64 of each
  mov r12d, 64
  mov r14, BUCKETS
4:
  mov rdi, r14
  xor esi, esi
  libc pthread_mutex_init
  lea rdi, [r14 + 64]
  xor esi, esi
  libc pthread_cond_init
  add r14, 128
  dec r12d
  jne 4b
  # the overflow handler, for SIGSEGV (11) and SIGBUS (10), on its own stack
  mov rdi, GUARD_STACK
  call layer_thread_guard_aligned
  sub rsp, 16                   # struct sigaction { handler, mask: u32, flags: int }
  lea rax, [rip + overflow]
  mov [rsp], rax
  mov dword ptr [rsp + 8], 0
  mov dword ptr [rsp + 12], 0x41 # SA_ONSTACK | SA_SIGINFO
  mov edi, 11
  mov rsi, rsp
  xor edx, edx
  libc sigaction
  mov edi, 10
  mov rsi, rsp
  xor edx, edx
  libc sigaction
  add rsp, 16
  mov rsp, r13
  jmp rbx

# sigaltstack of the 48 KiB at rdi, for the current thread. rsp is 8 below a 16 byte boundary on entry.
layer_thread_guard_aligned:
  sub rsp, 40                   # stack_t { sp, size, flags }
  mov [rsp], rdi
  mov qword ptr [rsp + 8], 49152
  mov qword ptr [rsp + 16], 0
  mov rdi, rsp
  xor esi, esi
  libc sigaltstack
  add rsp, 40
  ret

# The same for code that does not keep the stack aligned: rdi = the alternate stack.
.globl layer_thread_guard
layer_thread_guard:
  push rbp
  mov rbp, rsp
  and rsp, -16
  call layer_thread_guard_aligned
  mov rsp, rbp
  pop rbp
  ret

# Recursion past the end of a stack faults next to rsp: say so and exit with 101, as on Linux. Any other fault gets the
# default action back and happens again. handler(signal, info, context): info->si_addr is at 24, context->uc_mcontext
# at 48, and rsp at 72 of that.
overflow:
  push rbx
  mov rbx, rdi
  mov rax, [rsi + 24]
  mov rcx, [rdx + 48]
  sub rax, [rcx + 72]
  add rax, 4096
  cmp rax, 16777216
  jae 1f
  mov edi, 2
  lea rsi, [rip + overflow_text]
  mov edx, 22
  libc write
  mov edi, 101
  libc _exit
1:
  sub rsp, 16
  mov qword ptr [rsp], 0
  mov qword ptr [rsp + 8], 0
  mov rdi, rbx
  mov rsi, rsp
  xor edx, edx
  libc sigaction
  add rsp, 16
  pop rbx
  ret
overflow_text:
  .ascii "panic: stack overflow\n"

# ---------------------------------------------------------------- threads

# layer_thread_create(rdi: where the handle goes, rsi: function, rdx: argument) -> the pthread error number, 0 for
# success. A thread gets 8 MiB, like the main one. The caller may leave rsp unaligned.
.globl layer_thread_create
layer_thread_create:
  push rbp
  mov rbp, rsp
  push rbx
  push r12
  push r13
  push r14
  and rsp, -16
  sub rsp, 80                   # pthread_attr_t
  mov rbx, rdi
  mov r12, rsi
  mov r13, rdx
  mov rdi, rsp
  libc pthread_attr_init
  mov rdi, rsp
  mov esi, 8388608
  libc pthread_attr_setstacksize
  mov rdi, rbx
  mov rsi, rsp
  mov rdx, r12
  mov rcx, r13
  libc pthread_create
  mov r14d, eax
  mov rdi, rsp
  libc pthread_attr_destroy
  mov eax, r14d
  lea rsp, [rbp - 32]
  pop r14
  pop r13
  pop r12
  pop rbx
  pop rbp
  ret

# layer_thread_join(rdi: handle) -> error number
.globl layer_thread_join
layer_thread_join:
  push rbp
  mov rbp, rsp
  and rsp, -16
  xor esi, esi
  libc pthread_join
  mov rsp, rbp
  pop rbp
  ret

# ---------------------------------------------------------------- system calls

.globl layer_syscall
layer_syscall:
  push rbp
  mov rbp, rsp
  push rbx                      # [rbp - 8]
  push rdi                      # [rbp - 16]
  push rsi                      # [rbp - 24]
  push rdx                      # [rbp - 32]
  push r10                      # [rbp - 40]
  push r8                       # [rbp - 48]
  push r9                       # [rbp - 56]
  sub rsp, 8
  and rsp, -16
  case 0, sys_read
  case 1, sys_write
  case 2, sys_open
  case 3, sys_close
  case 7, sys_poll
  case 8, sys_lseek
  case 9, sys_mmap
  case 10, sys_mprotect
  case 11, sys_munmap
  case 13, sys_sigaction
  case 21, sys_access
  case 24, sys_yield
  case 25, sys_mremap
  case 33, sys_dup2
  case 35, sys_nanosleep
  case 39, sys_getpid
  case 41, sys_socket
  case 42, sys_connect
  case 43, sys_accept
  case 44, sys_sendto
  case 45, sys_recvfrom
  case 49, sys_bind
  case 50, sys_listen
  case 51, sys_getsockname
  case 52, sys_getpeername
  case 54, sys_setsockopt
  case 56, sys_fork
  case 57, sys_fork
  case 59, sys_execve
  case 60, sys_exit
  case 61, sys_wait4
  case 62, sys_kill
  case 72, sys_fcntl
  case 73, sys_flock
  case 74, sys_fsync
  case 75, sys_fsync
  case 77, sys_ftruncate
  case 79, sys_getcwd
  case 80, sys_chdir
  case 82, sys_rename
  case 83, sys_mkdir
  case 84, sys_rmdir
  case 86, sys_link
  case 87, sys_unlink
  case 88, sys_symlink
  case 89, sys_readlink
  case 90, sys_chmod
  case 95, sys_umask
  case 112, sys_setsid
  case 202, sys_futex
  case 217, sys_getdents
  case 228, sys_clock
  case 231, sys_exit
  case 257, sys_openat
  case 263, sys_unlinkat
  case 288, sys_accept
  case 293, sys_pipe2
  case 318, sys_random
  case 332, sys_statx
  ud2                           # a number the standard library does not use

# an int result: -1 means failure
int_result:
  movsxd rax, eax
# a ssize_t or pointer result
wide_result:
  cmp rax, -1
  je fail
leave:
  lea rsp, [rbp - 56]
  pop r9
  pop r8
  pop r10
  pop rdx
  pop rsi
  pop rdi
  pop rbx
  pop rbp
  ret

# -errno, with the Linux number where the two differ
fail:
  libc __error
  mov eax, dword ptr [rax]
  lea rcx, [rip + errno_table]
1:
  movzx edx, byte ptr [rcx]
  test edx, edx
  je 3f
  cmp eax, edx
  je 2f
  add rcx, 2
  jmp 1b
2:
  movzx eax, byte ptr [rcx + 1]
3:
  neg rax
  jmp leave
# (macOS, Linux)
errno_table:
  .byte 35, 11, 36, 115, 37, 114, 38, 88, 40, 90, 42, 92, 47, 97, 48, 98, 49, 99, 50, 100, 51, 101, 53, 103, 54, 104
  .byte 55, 105, 56, 106, 57, 107, 60, 110, 61, 111, 62, 40, 63, 36, 65, 113, 66, 39, 0, 0

sys_read:
  libc read
  jmp wide_result
sys_write:
  libc write
  jmp wide_result
sys_close:
  libc close
  jmp int_result
sys_lseek:
  libc lseek
  jmp wide_result
sys_munmap:
  libc munmap
  jmp int_result
sys_mprotect:
  libc mprotect
  jmp int_result
sys_nanosleep:
  libc nanosleep
  jmp int_result
sys_flock:
  libc flock
  jmp int_result
sys_ftruncate:
  libc ftruncate
  jmp int_result
sys_chdir:
  libc chdir
  jmp int_result
sys_rename:
  libc rename
  jmp int_result
sys_mkdir:
  libc mkdir
  jmp int_result
sys_rmdir:
  libc rmdir
  jmp int_result
sys_link:
  libc link
  jmp int_result
sys_symlink:
  libc symlink
  jmp int_result
sys_chmod:
  libc chmod
  jmp int_result
sys_access:
  libc access
  jmp int_result
sys_dup2:
  libc dup2
  jmp int_result
sys_poll:
  libc poll
  jmp int_result
sys_listen:
  libc listen
  jmp int_result
sys_fork:
  libc fork
  jmp int_result
sys_umask:
  libc umask
  movzx eax, ax               # a mode_t: the rest of the register is not set
  jmp leave
sys_setsid:
  libc setsid
  jmp int_result
sys_execve:
  libc execve
  jmp int_result
sys_wait4:
  mov rcx, r10
  libc wait4
  jmp int_result
sys_kill:
  libc kill
  jmp int_result
sys_getpid:
  libc getpid
  movsxd rax, eax
  jmp leave
sys_yield:
  libc sched_yield
  jmp int_result
sys_exit:
  libc exit
  ud2

# open(path, flags, mode) and openat(directory, path, flags, mode): the flag values differ; AT_FDCWD is -100 on Linux
# and -2 on macOS.
# eax = the macOS flags of the Linux flags in ecx
open_flags:
  mov eax, ecx
  and eax, 3
  bt ecx, 6
  jnc 1f
  or eax, 0x200                 # O_CREAT
1:
  bt ecx, 7
  jnc 1f
  or eax, 0x800                 # O_EXCL
1:
  bt ecx, 9
  jnc 1f
  or eax, 0x400                 # O_TRUNC
1:
  bt ecx, 10
  jnc 1f
  or eax, 0x8                   # O_APPEND
1:
  bt ecx, 11
  jnc 1f
  or eax, 0x4                   # O_NONBLOCK
1:
  bt ecx, 16
  jnc 1f
  or eax, 0x100000              # O_DIRECTORY
1:
  bt ecx, 17
  jnc 1f
  or eax, 0x100                 # O_NOFOLLOW
1:
  bt ecx, 19
  jnc 1f
  or eax, 0x1000000             # O_CLOEXEC
1:
  ret
sys_open:
  mov rcx, rsi
  call open_flags
  mov esi, eax
  variadic open
  jmp int_result
sys_openat:
  mov rcx, rdx
  call open_flags
  mov edx, eax
  mov rcx, r10
  cmp edi, -100
  jne 1f
  mov edi, -2
1:
  variadic openat
  jmp int_result

sys_unlink:
  mov rsi, rdi                  # unlinkat(AT_FDCWD, path, 0)
  mov edi, -100
  xor edx, edx
# unlinkat(directory, path, flags): AT_REMOVEDIR is 0x200 on Linux and 0x80 on macOS. macOS answers EPERM to the
# unlinking of a directory, Linux EISDIR.
sys_unlinkat:
  cmp edi, -100
  jne 1f
  mov edi, -2
1:
  xor eax, eax
  bt edx, 9
  jnc 2f
  mov eax, 0x80
2:
  mov edx, eax
  sub rsp, 176                  # [rsp]: the directory, the path, the flags; [rsp + 32]: struct stat
  mov [rsp], rdi
  mov [rsp + 8], rsi
  mov [rsp + 16], rdx
  libc unlinkat
  test eax, eax
  je 4f
  libc __error
  cmp dword ptr [rax], 1        # EPERM
  jne fail
  cmp qword ptr [rsp + 16], 0
  jne fail
  mov rdi, [rsp]
  mov rsi, [rsp + 8]
  lea rdx, [rsp + 32]
  mov ecx, 0x20                 # AT_SYMLINK_NOFOLLOW
  libc fstatat_INODE64
  test eax, eax
  jne 3f
  movzx eax, word ptr [rsp + 36]
  shr eax, 12
  cmp eax, 4                    # a directory
  jne 3f
  mov rax, -21                  # -EISDIR
  jmp leave
3:
  libc __error
  mov dword ptr [rax], 1
  jmp fail
4:
  xor eax, eax
  jmp leave

# mmap(address, length, protection, flags, fd, offset): MAP_ANONYMOUS is 0x20 on Linux and 0x1000 on macOS
sys_mmap:
  mov rax, r10
  mov ecx, eax
  and ecx, 0x13                 # MAP_SHARED, MAP_PRIVATE, MAP_FIXED
  bt eax, 5
  jnc 1f
  or ecx, 0x1000
1:
  libc mmap
  jmp wide_result

# mremap(address, size, new size, may move), which macOS does not have: a new mapping, a copy and an unmapping
sys_mremap:
  xor edi, edi
  mov rsi, rdx
  mov edx, 3
  mov ecx, 0x1002
  mov r8, -1
  xor r9d, r9d
  libc mmap
  cmp rax, -1
  je fail
  mov rbx, rax
  mov rdi, rax
  mov rsi, [rbp - 16]           # the old address
  mov rcx, [rbp - 24]           # the old size
  cmp rcx, [rbp - 32]
  cmova rcx, [rbp - 32]
  rep movsb
  mov rdi, [rbp - 16]
  mov rsi, [rbp - 24]
  libc munmap
  mov rax, rbx
  jmp leave

# getrandom(buffer, length, flags)
sys_random:
  mov rbx, rsi
  libc arc4random_buf
  mov rax, rbx
  jmp leave

# CLOCK_MONOTONIC is 1 on Linux and 6 on macOS
sys_clock:
  cmp edi, 1
  jne 1f
  mov edi, 6
1:
  libc clock_gettime
  jmp int_result

# getcwd answers the pointer on macOS and the length with its null on Linux
sys_getcwd:
  libc getcwd
  test rax, rax
  je fail
  mov rdi, rax
  libc strlen
  inc rax
  jmp leave

# fsync: on macOS it only reaches the drive's cache, so ask for F_FULLFSYNC (51), and keep fsync for the file systems
# that do not take it
sys_fsync:
  mov rbx, rdi
  mov esi, 51
  variadic fcntl
  cmp eax, -1
  je 1f
  xor eax, eax
  jmp leave
1:
  mov rdi, rbx
  libc fsync
  jmp int_result

# fcntl(fd, command, argument): F_DUPFD_CLOEXEC is 1030 on Linux and 67 on macOS; of the status flags the library
# sets only O_NONBLOCK, 0x800 on Linux and 4 on macOS
sys_fcntl:
  cmp rsi, 1030
  jne 1f
  mov esi, 67
1:
  cmp rsi, 4                    # F_SETFL
  jne 3f
  xor eax, eax
  bt edx, 11
  jnc 2f
  mov eax, 4
2:
  mov edx, eax
3:
  variadic fcntl
  jmp int_result

# rt_sigaction(signal, action, ...): only the handler of the action is used
sys_sigaction:
  mov rsi, [rsi]
  libc signal
  cmp rax, -1
  je fail
  xor eax, eax
  jmp leave

# pipe2(descriptors, flags): a pipe, then close-on-exec, which the library always asks for
sys_pipe2:
  mov rbx, rdi
  libc pipe
  test eax, eax
  jne fail
  mov edi, [rbx]
  mov esi, 2                    # F_SETFD
  mov edx, 1
  variadic fcntl
  mov edi, [rbx + 4]
  mov esi, 2
  mov edx, 1
  variadic fcntl
  xor eax, eax
  jmp leave

# futex(word, operation, value): 129 wakes, anything else sleeps while the word holds `value`. The waker changes the
# word before it takes the mutex, so no wake-up is lost; extra ones are allowed, every sleeper checks again.
sys_futex:
  mov rbx, rdi
  shr rbx, 2
  and ebx, 63
  shl rbx, 7
  add rbx, BUCKETS
  mov rdi, rbx
  libc pthread_mutex_lock
  sub rsp, 16
  mov qword ptr [rsp], 0        # the result
  test qword ptr [rbp - 24], 1
  jne 2f
  mov rdi, [rbp - 16]
  mov eax, [rdi]
  cmp eax, dword ptr [rbp - 32]
  jne 1f
  lea rdi, [rbx + 64]
  mov rsi, rbx
  libc pthread_cond_wait
  jmp 3f
1:
  mov qword ptr [rsp], -11      # -EAGAIN: the word no longer holds the value
  jmp 3f
2:
  lea rdi, [rbx + 64]
  libc pthread_cond_broadcast
3:
  mov rdi, rbx
  libc pthread_mutex_unlock
  mov rax, [rsp]
  jmp leave

# readlink(path, buffer, size): "/proc/self/exe" is the resolved path of _NSGetExecutablePath
sys_readlink:
  lea rcx, [rip + self_exe]
  xor eax, eax
1:
  mov r8b, [rdi + rax]
  cmp r8b, [rcx + rax]
  jne 4f
  inc rax
  test r8b, r8b
  jne 1b
  sub rsp, 2080                 # the size at 0, the path as the loader has it at 16, resolved at 1040
  mov dword ptr [rsp], 1024
  lea rdi, [rsp + 16]
  mov rsi, rsp
  libc _NSGetExecutablePath
  test eax, eax
  jne fail
  lea rdi, [rsp + 16]
  lea rsi, [rsp + 1040]
  libc realpath
  test rax, rax
  je fail
  lea rdi, [rsp + 1040]
  libc strlen
  cmp rax, [rbp - 32]
  cmova rax, [rbp - 32]         # no more than the buffer holds
  mov rdi, [rbp - 24]
  lea rsi, [rsp + 1040]
  mov rcx, rax
  rep movsb
  jmp leave
4:
  libc readlink
  jmp wide_result
self_exe:
  .asciz "/proc/self/exe"

# getdents64(fd, buffer, size) through `__getdirentries64`, rewriting each record where it is: macOS has the name
# length at 18, the type at 20 and the name at 21; Linux the type at 18 and the name at 19.
sys_getdents:
  mov rbx, rsi
  sub rsp, 16                   # the position, which is not used
  mov rcx, rsp
  libc __getdirentries64
  cmp rax, -1
  je fail
  xor edx, edx                  # the offset of the record
1:
  cmp rdx, rax
  jge leave
  lea rdi, [rbx + rdx]
  movzx r8d, word ptr [rdi + 16]  # record length
  movzx r9d, word ptr [rdi + 18]  # name length
  movzx r10d, byte ptr [rdi + 20] # type
  xor ecx, ecx
2:
  mov sil, [rdi + rcx + 21]
  mov [rdi + rcx + 19], sil
  inc rcx
  cmp rcx, r9
  jbe 2b                        # the name and its null
  mov [rdi + 18], r10b
  add rdx, r8
  jmp 1b

# statx(directory, path, flags, mask, buffer) through fstat/fstatat: the fields the library reads, where it reads them.
# A macOS `struct stat`: dev 0, mode 4, ino 8, mtime 48 and 56, size 96.
sys_statx:
  mov rbx, r8
  sub rsp, 160
  cmp byte ptr [rsi], 0         # an empty path with AT_EMPTY_PATH (0x1000) means the descriptor itself
  jne 1f
  bt edx, 12
  jnc 1f
  mov rsi, rsp
  libc fstat_INODE64
  jmp 3f
1:
  cmp edi, -100
  jne 2f
  mov edi, -2
2:
  xor ecx, ecx                  # AT_SYMLINK_NOFOLLOW is 0x100 on Linux and 0x20 on macOS
  bt edx, 8
  jnc 4f
  mov ecx, 0x20
4:
  mov rdx, rsp
  libc fstatat_INODE64
3:
  test eax, eax
  jne fail
  mov ax, [rsp + 4]
  mov [rbx + 28], ax            # mode
  mov rax, [rsp + 8]
  mov [rbx + 32], rax           # inode
  mov rax, [rsp + 96]
  mov [rbx + 40], rax           # size
  mov rax, [rsp + 48]
  mov [rbx + 112], rax          # modification seconds
  mov rax, [rsp + 56]
  mov [rbx + 120], rax          # and nanoseconds
  mov eax, [rsp]
  mov [rbx + 136], rax          # device
  xor eax, eax
  jmp leave

# ---------------------------------------------------------------- sockets

# close-on-exec, and SO_NOSIGPIPE so that a write to a closed connection answers EPIPE instead of a signal, on the
# socket in ebx
prepare_socket:
  sub rsp, 24
  mov edi, ebx
  mov esi, 2                    # F_SETFD
  mov edx, 1
  variadic fcntl
  mov dword ptr [rsp], 1
  mov edi, ebx
  mov esi, 0xffff               # SOL_SOCKET
  mov edx, 0x1022               # SO_NOSIGPIPE
  mov rcx, rsp
  mov r8d, 4
  libc setsockopt
  add rsp, 24
  ret

# socket(domain, type, protocol): IPv6 is 10 on Linux and 30 on macOS; SOCK_CLOEXEC does not exist
sys_socket:
  cmp edi, 10
  jne 1f
  mov edi, 30
1:
  and esi, 15
  libc socket
  cmp eax, -1
  je int_result
  mov ebx, eax
  call prepare_socket
  mov eax, ebx
  jmp leave

# Copies the address at [rbp - 24] (Linux: the family in two bytes, IPv6 is 10) of length [rbp - 32] to rdi as macOS
# wants it: its length, then the family, IPv6 being 30.
socket_address:
  mov rsi, [rbp - 24]
  mov rax, [rsi]
  mov [rdi], rax
  mov rax, [rsi + 8]
  mov [rdi + 8], rax
  mov rax, [rsi + 16]
  mov [rdi + 16], rax
  mov rax, [rsi + 24]
  mov [rdi + 24], rax
  mov al, [rdi]
  cmp al, 10
  jne 1f
  mov al, 30
1:
  mov [rdi + 1], al
  mov rax, [rbp - 32]
  mov [rdi], al
  ret

sys_bind:
  cmp byte ptr [rsi], 1         # a Unix address: set sun_len and sun_family in place
  jne 1f
  mov [rsi], dl
  mov byte ptr [rsi + 1], 1
  libc bind
  jmp int_result
1:
  sub rsp, 32
  mov rbx, rdi
  mov rdi, rsp
  call socket_address
  mov rdi, rbx
  mov rsi, rsp
  mov rdx, [rbp - 32]
  libc bind
  jmp int_result

# sendto(fd, buffer, length, flags, address, address length), without the Linux flag MSG_NOSIGNAL
sys_sendto:
  xor ecx, ecx
  test r8, r8
  jne 1f
  xor r9d, r9d
  libc sendto
  jmp wide_result
1:
  sub rsp, 32
  mov rsi, r8                   # the address: copied as socket_address does, from r8 and r9
  mov rax, [rsi]
  mov [rsp], rax
  mov rax, [rsi + 8]
  mov [rsp + 8], rax
  mov rax, [rsi + 16]
  mov [rsp + 16], rax
  mov rax, [rsi + 24]
  mov [rsp + 24], rax
  mov al, [rsp]
  cmp al, 10
  jne 2f
  mov al, 30
2:
  mov [rsp + 1], al
  mov [rsp], r9b
  mov rsi, [rbp - 24]
  mov r8, rsp
  libc sendto
  jmp wide_result

# the address macOS wrote at rdi, as Linux writes it
linux_address:
  mov al, [rdi + 1]
  cmp al, 30
  jne 1f
  mov al, 10
1:
  mov [rdi], al
  mov byte ptr [rdi + 1], 0
  ret

sys_recvfrom:
  mov rcx, r10
  libc recvfrom
  cmp rax, -1
  je fail
  mov rdi, [rbp - 48]           # the sender's address
  test rdi, rdi
  je leave
  mov rbx, rax
  call linux_address
  mov rax, rbx
  jmp leave

sys_getsockname:
  libc getsockname
  jmp named
sys_getpeername:
  libc getpeername
named:
  test eax, eax
  jne fail
  mov rdi, [rbp - 24]
  call linux_address
  xor eax, eax
  jmp leave

# setsockopt(fd, level, option, value, length): the socket level and its option numbers differ
sys_setsockopt:
  mov rcx, r10
  cmp esi, 1
  jne 3f
  lea rax, [rip + option_table]
1:
  cmp word ptr [rax], 0
  je 2f
  cmp dx, word ptr [rax]
  je 4f
  add rax, 4
  jmp 1b
4:
  movzx edx, word ptr [rax + 2]
  mov esi, 0xffff
3:
  libc setsockopt
  jmp int_result
2:
  mov rax, -92                  # -ENOPROTOOPT
  jmp leave
# (Linux, macOS): reuse address, buffers, keep alive, receive and send timeouts
option_table:
  .short 2, 4, 7, 0x1001, 8, 0x1002, 9, 8, 20, 0x1006, 21, 0x1005, 0, 0

# eax = the milliseconds of the timeout `option` (edx) of the socket ebx, 0 for none
timeout_of:
  sub rsp, 40                   # the timeval at 0, its length at 16
  mov qword ptr [rsp], 0
  mov qword ptr [rsp + 8], 0
  mov dword ptr [rsp + 16], 16
  mov edi, ebx
  mov esi, 0xffff
  mov rcx, rsp
  lea r8, [rsp + 16]
  libc getsockopt
  mov rax, [rsp]
  imul rcx, rax, 1000
  mov eax, [rsp + 8]
  xor edx, edx
  mov esi, 1000
  div esi
  add rax, rcx
  add rsp, 40
  ret

# poll of the one descriptor ebx for the events in esi during edx milliseconds
wait_for:
  sub rsp, 24
  mov [rsp], ebx
  mov dword ptr [rsp + 4], esi
  mov rdi, rsp
  mov esi, 1
  libc poll
  add rsp, 24
  ret

# accept(fd, ...): macOS does not apply the receive timeout of a listener to it, so wait with poll first
sys_accept:
  mov ebx, edi
  mov edx, 0x1006               # SO_RCVTIMEO
  call timeout_of
  test eax, eax
  je 1f
  mov edx, eax
  mov esi, 1                    # POLLIN
  call wait_for
  cmp eax, -1
  je int_result
  test eax, eax
  jne 1f
  mov rax, -11                  # -EAGAIN, as Linux answers when the time is over
  jmp leave
1:
  mov edi, ebx
  xor esi, esi
  xor edx, edx
  libc accept
  cmp eax, -1
  je int_result
  mov ebx, eax
  call prepare_socket
  mov eax, ebx
  jmp leave

# connect(fd, address, length): macOS does not apply the send timeout to it, so with one the socket is made
# non-blocking for the attempt. Stack: the address at 0, the flags at 32, the error at 36, its length at 40, the
# timeout at 44.
sys_connect:
  cmp byte ptr [rsi], 1
  jne 1f
  mov [rsi], dl
  mov byte ptr [rsi + 1], 1
  libc connect
  jmp int_result
1:
  mov ebx, edi
  sub rsp, 48
  mov rdi, rsp
  call socket_address
  mov edx, 0x1005               # SO_SNDTIMEO
  call timeout_of
  mov [rsp + 44], eax
  test eax, eax
  jne 2f
  mov edi, ebx
  mov rsi, rsp
  mov rdx, [rbp - 32]
  libc connect
  jmp int_result
2:
  mov edi, ebx
  mov esi, 3                    # F_GETFL
  variadic fcntl
  mov [rsp + 32], eax
  mov edx, eax
  or edx, 4                     # O_NONBLOCK
  mov edi, ebx
  mov esi, 4                    # F_SETFL
  variadic fcntl
  mov dword ptr [rsp + 36], 0
  mov edi, ebx
  mov rsi, rsp
  mov rdx, [rbp - 32]
  libc connect
  cmp eax, -1
  jne 4f                        # made at once
  libc __error
  mov eax, [rax]
  mov [rsp + 36], eax
  cmp eax, 36                   # EINPROGRESS
  jne 4f
  mov edx, [rsp + 44]
  mov esi, 4                    # POLLOUT
  call wait_for
  test eax, eax
  jle 4f                        # the error stays EINPROGRESS, which std.net reports as a timeout
  mov dword ptr [rsp + 40], 4
  mov dword ptr [rsp + 36], 0
  mov edi, ebx
  mov esi, 0xffff
  mov edx, 0x1007               # SO_ERROR
  lea rcx, [rsp + 36]
  lea r8, [rsp + 40]
  libc getsockopt
4:
  mov edx, [rsp + 32]
  mov edi, ebx
  mov esi, 4
  variadic fcntl
  cmp dword ptr [rsp + 36], 0
  jne 5f
  xor eax, eax
  jmp leave
5:
  libc __error
  mov ecx, [rsp + 36]
  mov [rax], ecx
  jmp fail
