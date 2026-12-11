# Guía: cómo conectar un core RISC-V básico (y correr el mismo programa en Spike)

Esta guía explica, paso a paso y con los números reales que vas a ver en tu terminal, cómo
se arma el sistema RISC-V más pequeño que sirve para algo: **un core, una RAM y tres
registros de periféricos**. Al final sabrás qué pasa desde que se suelta el reset hasta que
el programa imprime `bye`, y por qué el mismo programa da los mismos resultados en
Verilator (RTL) y en Spike (modelo de la ISA), pero con tiempos distintos.

Contenido:

1. Instalación
2. Las piezas y el mapa de memoria
3. El core: la interfaz de memoria de PicoRV32
4. La RAM y el decodificador de direcciones
5. El testbench en C++ (Verilator)
6. El software: de `hello.c` a un archivo `.hex`
7. Arranque: las primeras 15 instrucciones
8. Hablar con los periféricos (MMIO)
9. El mismo programa en Spike (HTIF)
10. Programa en ensamblador
11. Ver las ondas
12. Rendimiento: CPI en RTL vs Spike
13. Ejercicios
14. Problemas comunes

---

## 1. Instalación

Probado en **Ubuntu 24.04** (nativo o WSL2 en Windows).

```bash
git clone https://github.com/hackko/riscv-basic-soc.git
cd riscv-basic-soc
bash scripts/setup_ubuntu.sh
```

El script instala con `apt`:

| Paquete | Para qué |
| --- | --- |
| `verilator` (5.020) | Convierte el Verilog a C++ y lo compila: es el simulador del RTL |
| `gcc-riscv64-unknown-elf` (13.2) | Compilador cruzado de C/ensamblador a RISC-V. Aunque dice *riscv64*, con `-march=rv32im -mabi=ilp32` genera código de 32 bits |
| `gtkwave` | Visor de formas de onda (`.vcd`) |
| `python3` | Script `bin2hex.py` |
| `clang lld llvm` | Lo usa el proyecto mini-npu; aquí es opcional |

Y compila **Spike** desde el código fuente (no hay paquete de apt) en `/opt/riscv`, con un
enlace en `/usr/local/bin/spike`. Tarda unos 10 minutos la primera vez. Pasos que hace:

```bash
git clone https://github.com/riscv-software-src/riscv-isa-sim.git ~/src/riscv-isa-sim
cd ~/src/riscv-isa-sim
git checkout 6e069e9                 # versión probada
git submodule update --init          # sin esto falla: falta berkeley-softfloat-3
mkdir build && cd build
../configure --prefix=/opt/riscv --without-boost --without-boost-asio --without-boost-regex
make -j$(nproc) && sudo make install
sudo ln -sf /opt/riscv/bin/spike /usr/local/bin/spike
```

Comprueba:

```bash
verilator --version                 # Verilator 5.020
riscv64-unknown-elf-gcc --version   # 13.2.0
spike --help | head -1              # Spike RISC-V ISA Simulator 1.1.1-dev
```

Luego:

```bash
make all-runs     # = make run + make spike + make asm
```

## 2. Las piezas y el mapa de memoria

Un SoC (System on Chip) mínimo tiene:

- **CPU**: ejecuta instrucciones. Aquí es **PicoRV32**, un core RV32IM pequeño y muy usado
  para aprender (un solo archivo Verilog, licencia ISC).
- **Memoria**: guarda el programa, las variables y la pila.
- **Periféricos**: la forma de comunicarse con el mundo (UART, LEDs, timers...).
- **Interconexión**: decide, según la dirección, quién contesta cada acceso.

El **mapa de memoria** es el contrato entre el hardware y el software:

| Dirección | Tamaño | Qué es | Lectura / escritura |
| --- | --- | --- | --- |
| `0x8000_0000` | 64 KiB | RAM: código, datos y pila | L/E |
| `0x1000_0000` | 4 B | `UART_TX`: el byte escrito se imprime | E |
| `0x1000_0004` | 4 B | `SIM_EXIT`: el valor escrito es el código de salida | E |
| `0x1000_0008` | 4 B | `LEDS`: 8 bits que el testbench muestra | E |
| cualquier otra | | `BUS ERROR` en la consola | |

¿Por qué la RAM empieza en `0x80000000`? Porque es la dirección donde Spike (y la mayoría
de las plataformas RISC-V, como QEMU `virt`) cargan el programa. Así el **mismo** linker
script sirve para los dos.

## 3. El core: la interfaz de memoria de PicoRV32

PicoRV32 tiene una interfaz de memoria muy simple ("native memory interface"). Todo
acceso, sea leer una instrucción, leer un dato o escribir, usa las mismas señales:

| Señal | Dirección | Significado |
| --- | --- | --- |
| `mem_valid` | core → bus | "Quiero hacer un acceso" |
| `mem_instr` | core → bus | 1 si es lectura de instrucción (fetch) |
| `mem_addr[31:0]` | core → bus | Dirección |
| `mem_wstrb[3:0]` | core → bus | Qué bytes escribir. `0000` = lectura |
| `mem_wdata[31:0]` | core → bus | Dato a escribir |
| `mem_ready` | bus → core | "Listo, terminé" |
| `mem_rdata[31:0]` | bus → core | Dato leído (válido cuando `mem_ready=1`) |

El **handshake** es: el core pone `mem_valid=1` y lo deja así hasta que ve `mem_ready=1`.
Ese ciclo el acceso termina. El core puede tardar lo que quiera en recibir `mem_ready`: así
se modela una memoria lenta (ejercicio 3).

`mem_wstrb` explica cómo funcionan los `sb` (store byte) y `sh` (store half):

| Instrucción | Dirección | `mem_wstrb` | `mem_wdata` |
| --- | --- | --- | --- |
| `sw x1, 0(x2)` | ...00 | `1111` | el registro completo |
| `sh x1, 2(x2)` | ...10 | `1100` | la mitad baja repetida en ambas mitades |
| `sb x1, 3(x2)` | ...11 | `1000` | el byte repetido en los 4 carriles |

La dirección que ve el bus siempre está alineada a 4; `mem_wstrb` dice qué carril escribir.

Los parámetros que usamos (en `rtl/basic_soc.sv`):

```systemverilog
picorv32 #(
    .ENABLE_COUNTERS (1),             // rdcycle / rdinstret (csrr cycle/instret)
    .ENABLE_MUL      (1),             // extensión M: mul, mulh...
    .ENABLE_DIV      (1),             //              div, rem...
    .BARREL_SHIFTER  (1),             // desplazamientos en 1 ciclo
    .COMPRESSED_ISA  (0),             // sin instrucciones de 16 bits (RV32C)
    .PROGADDR_RESET  (32'h8000_0000), // primera instrucción después del reset
    .STACKADDR       (32'h8001_0000)  // valor inicial de sp = fin de la RAM
) cpu (...);
```

Las demás salidas (`mem_la_*`, `pcpi_*`, `irq`, `trace_*`) no se usan aquí y se dejan
desconectadas o en cero.

## 4. La RAM y el decodificador de direcciones

**Carga del programa.** Antes de que el core arranque, la RAM se llena desde un archivo
de texto con una palabra hexadecimal por línea:

```systemverilog
logic [31:0] ram [0:RAM_WORDS-1];
initial if ($value$plusargs("firmware=%s", fw)) $readmemh(fw, ram);
```

Es una "puerta trasera" (*backdoor*): en simulación y emulación se carga la memoria
directamente, sin pasar por el core.

**Decodificador.** Compara la dirección con cada rango:

```systemverilog
is_ram  = (mem_addr >= RAM_BASE) && (mem_addr < RAM_BASE + 4 * RAM_WORDS);
is_uart = (mem_addr == 32'h1000_0000);
is_exit = (mem_addr == 32'h1000_0004);
is_leds = (mem_addr == 32'h1000_0008);
```

El índice de palabra en la RAM es `mem_addr[15:2]`: los bits `[1:0]` son el byte dentro
de la palabra y 64 KiB = 2^16, así que los bits `[15:2]` dan las 16 384 palabras.

**Respuesta.** Un solo `always_ff`: si hay `mem_valid` y todavía no se ha respondido,
el siguiente ciclo sube `mem_ready` y:

- RAM: devuelve `ram[idx]` y escribe solo los bytes que indica `mem_wstrb`.
- UART: `$write("%c", ...)` imprime el carácter en la terminal.
- EXIT: guarda el código y avisa al testbench (`exit_valid`).
- LEDS: guarda el valor y avisa al testbench (`leds_changed`).
- Otra dirección: imprime `BUS ERROR` (muy útil para encontrar punteros rotos).

Cada acceso tarda **un ciclo de espera**. Eso, sumado a que PicoRV32 no tiene pipeline,
es por qué una instrucción tarda de 3 a 6 ciclos (sección 12).

## 5. El testbench en C++ (Verilator)

Verilator convierte `basic_soc.sv` + `picorv32.v` en una clase de C++ (`Vbasic_soc`).
`sim/tb.cpp` es el `main()` que la usa:

1. Crea el modelo y lee los argumentos `+firmware=`, `+trace`, `+max-cycles=`.
2. Mantiene `resetn=0` algunos ciclos y luego lo suelta.
3. En un bucle: `clk=0; eval(); clk=1; eval();` = un ciclo de reloj.
4. Cada ciclo revisa las salidas: `leds_changed` (imprime los LEDs como `..#.....`),
   `exit_valid` (termina con ese código), `trap` (el core se detuvo por una instrucción
   ilegal o un acceso desalineado), y un límite de ciclos (`TIMEOUT`).

El comando que genera el simulador (lo hace `make`):

```bash
verilator --cc --exe --build -j 0 --top-module basic_soc -Wno-fatal \
    third_party/picorv32/picorv32.v rtl/basic_soc.sv sim/tb.cpp --Mdir build/obj_dir
# resultado: build/obj_dir/Vbasic_soc
```

## 6. El software: de `hello.c` a un archivo `.hex`

```
hello.c + start.S + platform.c --gcc--> hello_soc.elf --objcopy--> .bin --bin2hex.py--> .hex
```

Las banderas importantes (en el `Makefile`):

| Bandera | Por qué |
| --- | --- |
| `-march=rv32im_zicsr` | Instrucciones que tiene PicoRV32: base I, M (mul/div) y `csrr` para los contadores |
| `-mabi=ilp32` | int, long y punteros de 32 bits; sin registros de punto flotante |
| `-ffreestanding -nostdlib -nostartfiles` | No hay sistema operativo ni biblioteca de C: el arranque y el `printf` son nuestros |
| `-T sw/common/link.ld` | Dónde va cada sección en memoria |
| `-DPLATFORM_SOC` / `-DPLATFORM_SPIKE` | Qué versión de `platform.c` se compila |

**El linker script** (`sw/common/link.ld`) dice: todo en la RAM de `0x80000000`, primero
`.text.start` (para que `_start` quede justo en la dirección de reset), luego código,
constantes, datos, la sección `.tohost` (solo Spike) y `.bss`. La pila empieza en
`__stack_top = 0x80010000` y crece hacia abajo; por eso `data[]`, que es una variable local
de `main`, está en `0x8000ffb0`.

**`bin2hex.py`** convierte el binario plano en palabras de 32 bits *little-endian*, una por
línea, que es lo que espera `$readmemh`.

Para ver el código máquina:

```bash
make dis                      # objdump de hello_soc.elf
riscv64-unknown-elf-objdump -d build/hello_soc.elf | less
```

**¿Por qué `volatile`?** Si escribes `fibonacci(30)` con una constante, GCC con `-O2`
calcula 832040 al compilar y el core nunca ejecuta el ciclo. `volatile` obliga a leer el
valor de memoria en tiempo de ejecución. Siempre revisa el desensamblado cuando midas algo.

## 7. Arranque: las primeras 15 instrucciones

Esto es lo que ejecuta el core desde `0x80000000` (salida real de `objdump`):

```
80000000 <_start>:
80000000:  auipc sp,0x10            # sp = pc + 0x10000 = 0x80010000   ┐ la sp, __stack_top
80000004:  mv    sp,sp              #                                   ┘
80000008:  auipc t0,0x0             # t0 = __bss_start                  ┐
8000000c:  addi  t0,t0,1464         #                                   │ limpiar .bss
80000010:  auipc t1,0x0             # t1 = __bss_end                    │ (variables globales
80000014:  addi  t1,t1,1456         #                                   │  sin valor inicial = 0)
80000018:  bgeu  t0,t1,80000028     # ¿terminé?                         │
8000001c:  sw    zero,0(t0)         # escribe 0                         │
80000020:  addi  t0,t0,4            #                                   │
80000024:  j     80000018           #                                   ┘
80000028:  auipc ra,0x0             # call main
8000002c:  jalr  284(ra)            #   -> 0x80000144
80000030:  auipc ra,0x0             # call platform_exit(a0)
80000034:  jalr  36(ra)             #   a0 = valor que devolvió main
80000038:  j     80000038           # nunca debería llegar aquí
```

Observa:

- `la` (load address) es una pseudo-instrucción: se convierte en `auipc` + `addi`. `auipc`
  suma una constante al PC; así el código funciona sin importar dónde se cargue.
- `call` es `auipc ra` + `jalr`: guarda la dirección de regreso en `ra` (x1).
- La convención de llamadas (ABI): argumentos en `a0`–`a7`, valor de retorno en `a0`,
  dirección de retorno en `ra`, pila en `sp`.
- Las direcciones exactas cambian si modificas el programa; el patrón no.

## 8. Hablar con los periféricos (MMIO)

En RISC-V no hay instrucciones especiales de entrada/salida: un periférico es una
dirección de memoria (**MMIO**, memory-mapped I/O). Imprimir una letra es un `sw`:

```c
#define UART_TX (*(volatile uint32_t *)0x10000000u)
void platform_putc(char c) { UART_TX = (uint32_t)(uint8_t)c; }
```

```
8000003c <platform_putc>:
8000003c:  lui  a5,0x10000      # a5 = 0x10000000
80000040:  sw   a0,0(a5)        # escribe el carácter (a0) en UART_TX
80000044:  ret
```

En el bus eso se ve como un acceso con `mem_addr=0x10000000` y `mem_wstrb=1111`; el
decodificador activa `is_uart` y el RTL hace `$write`. El `volatile` impide que el
compilador elimine o junte escrituras "que nadie lee".

Lo mismo para los LEDs (`0x10000008`) y para terminar (`0x10000004`). Cuando `main`
devuelve 0, `platform_exit(0)` escribe 0 en `SIM_EXIT` y el testbench imprime
`[tb] program exited with code 0 after 15573 cycles`.

## 9. El mismo programa en Spike (HTIF)

**Spike** es el simulador oficial de la ISA RISC-V. No modela buses, caches ni ciclos
reales: ejecuta cada instrucción exactamente como dice la especificación. Se usa como
**modelo de referencia**: si el RTL y Spike no coinciden, hay un bug (casi siempre en el
RTL). En `riscv-verilator-tests` se hace esa comparación instrucción por instrucción.

Spike no tiene nuestra UART en `0x10000000`. Para comunicarse con el exterior usa **HTIF**
(Host-Target Interface): dos variables de 64 bits llamadas `tohost` y `fromhost`. Spike
encuentra sus direcciones buscando esos nombres en la tabla de símbolos del ELF.

| El programa escribe en `tohost` | Spike hace |
| --- | --- |
| `(código << 1) \| 1` (número impar) | Termina la simulación con `exit(código)` |
| La dirección de `magic_mem` (número par) | Ejecuta una *syscall* en la PC: `magic_mem = {número, a0, a1, a2}`, responde escribiendo `fromhost` |

Imprimir un carácter es la syscall `write` (número 64) con `fd=1` (stdout):

```c
magic_mem[0] = 64; magic_mem[1] = 1; magic_mem[2] = (uintptr_t)&ch; magic_mem[3] = 1;
tohost = (uintptr_t)magic_mem;   // "host, ejecuta esto"
while (fromhost == 0) { }        // espera la respuesta
fromhost = 0;
```

Ese es todo el cambio: `platform.c` tiene las dos versiones y `hello.c` no sabe en qué
plataforma corre. Así se escribe firmware real: una capa pequeña de soporte de tarjeta
(BSP) y código portable encima.

El comando (lo hace `make spike`):

```bash
spike --isa=rv32im_zicsr_zicntr -m0x80000000:0x10000 build/hello_spike.elf
```

| Opción | Significado |
| --- | --- |
| `--isa=rv32im_zicsr_zicntr` | Un core de 32 bits con I, M, CSRs y los contadores `cycle`/`instret` (igual que PicoRV32) |
| `-m0x80000000:0x10000` | 64 KiB de RAM en `0x80000000` (igual que nuestra RAM) |

Otras formas útiles de correr Spike:

```bash
spike -l --isa=rv32im_zicsr_zicntr -m0x80000000:0x10000 build/hello_spike.elf 2>&1 | head -30
#   -l: imprime cada instrucción ejecutada (pc, código, desensamblado)

spike -l --log-commits --isa=rv32im_zicsr_zicntr -m0x80000000:0x10000 build/hello_spike.elf 2>&1 | head -30
#   además muestra el registro escrito: "core 0: 3 0x80000000 (0x00010117) x2 0x80010000"

spike -d --isa=rv32im_zicsr_zicntr -m0x80000000:0x10000 build/hello_spike.elf
#   depurador: "until pc 0 0x<main>" (la dirección sale de: nm build/hello_spike.elf | grep main),
#   "reg 0 a0" muestra un registro, Enter = 1 instrucción, "q" sale
```

Las primeras instrucciones del log (direcciones `0x1000`...) son la ROM de arranque de
Spike, que salta a `0x80000000`. Después verás las mismas 15 instrucciones de la sección 7.

## 10. Programa en ensamblador

`sw/apps/asm_hello.S` hace lo mismo sin una sola línea de C (`make asm`):

```asm
_start:
    li   t0, 0x10000000        # t0 = dirección de UART_TX
    la   t1, message           # t1 = puntero al texto
print_loop:
    lbu  t2, 0(t1)             # t2 = un byte del texto
    beqz t2, blink             # ¿byte 0? fin del texto
    sw   t2, 0(t0)             # mándalo a la UART
    addi t1, t1, 1             # siguiente carácter
    j    print_loop
blink:
    li   t0, 0x10000008        # LEDS
    li   t3, 1                 # un LED encendido
    li   t4, 0x100
blink_loop:
    sw   t3, 0(t0)
    slli t3, t3, 1             # recorre el LED a la izquierda
    bne  t3, t4, blink_loop
    li   t0, 0x10000004        # SIM_EXIT
    li   a0, 0
    sw   a0, 0(t0)             # fin, código 0
```

No necesita pila (no llama funciones) ni limpiar `.bss` (no tiene variables). Termina en
~1 000 ciclos. Es la mejor forma de ver en las ondas cada instrucción una por una.

## 11. Ver las ondas

```bash
make clean
make TRACE=1 asm          # genera build/wave.vcd
gtkwave build/wave.vcd
```

En GTKWave agrega, dentro de `TOP.basic_soc`: `clk`, `resetn`, `mem_valid`, `mem_instr`,
`mem_addr`, `mem_wstrb`, `mem_wdata`, `mem_ready`, `mem_rdata`, `leds`, y dentro de `cpu`:
`reg_pc`. Qué buscar:

1. **El primer fetch:** después de que `resetn` sube, `mem_valid=1`, `mem_instr=1`,
   `mem_addr=0x80000000`. Un ciclo después `mem_ready=1` y `mem_rdata` es la primera
   instrucción (compara con el `objdump`).
2. **Un acceso a la UART:** `mem_addr=0x10000000`, `mem_wstrb=1111`, `mem_wdata=0x48`
   ('H').
3. **Un `lbu`:** `mem_wstrb=0000` (lectura) y la dirección alineada a 4; el core extrae el
   byte correcto dentro de la palabra.
4. **Cuántos ciclos tarda una instrucción:** cuenta los ciclos entre dos fetches seguidos.

## 12. Rendimiento: CPI en RTL vs Spike

`hello.c` lee los contadores `cycle` e `instret` antes y después del cálculo:

| | Instrucciones | Ciclos | CPI |
| --- | --- | --- | --- |
| PicoRV32 (Verilator) | 355 | 1965 | 5.53 |
| Spike | 355 | 354 | ~1 |

- **Las instrucciones son iguales**: es el mismo programa y la ISA dice exactamente qué
  hace cada una. Si no fueran iguales habría un bug.
- **Los ciclos no**: Spike no modela tiempo (en Spike `cycle` avanza 1 por instrucción).
  PicoRV32 no tiene pipeline: cada instrucción necesita su fetch (1 acceso al bus + 1 ciclo
  de espera), decodificación, ejecución y, si es carga o store, otro acceso. Las `mul`
  iterativas y las `div` tardan ~32 ciclos más.
- Un core con pipeline de 5 etapas tendría CPI cercano a 1; uno superescalar fuera de
  orden, menor que 1.

Esto es exactamente la diferencia entre un **modelo de arquitectura** (qué resultado da) y
un **modelo de microarquitectura / RTL** (cuánto tarda y cómo).

## 13. Ejercicios

Haz uno a la vez y corre `make all-runs` después de cada cambio.

1. **Mide por partes.** Mueve las lecturas de `read_cycles()` para medir solo `fibonacci`,
   solo la `mul`, solo la `div`. ¿Cuál tiene el CPI más alto? ¿Por qué?
2. **Un bus error a propósito.** Escribe en `*(volatile uint32_t *)0x20000000 = 1;` y mira
   el mensaje `BUS ERROR`. En un chip real eso sería una excepción de acceso.
3. **RAM lenta.** En `basic_soc.sv`, agrega un contador para que la RAM tarde 3 ciclos en
   responder (no subas `mem_ready` hasta que el contador llegue a 3). ¿Cuánto sube el CPI?
   Así se ve el efecto de la latencia de memoria (el "memory wall").
4. **Un periférico nuevo: timer.** Agrega un registro de solo lectura en `0x1000000C` que
   cuente ciclos desde el reset. Úsalo desde C y compáralo con `csrr cycle`.
5. **Un periférico de entrada.** Agrega `SWITCHES` en `0x10000010` (lectura) controlado
   desde `tb.cpp` (por ejemplo, el valor de `+switches=5`). Haz que `hello.c` elija qué
   imprimir según los switches.
6. **Quita la extensión M.** Pon `ENABLE_MUL=0, ENABLE_DIV=0` y corre `make run`. El core
   hace `trap` en la primera `mul`. Luego compila con `-march=rv32i_zicsr` (GCC usa
   `__mulsi3` de `libgcc`) y vuelve a correr: funciona, pero ¿cuántos ciclos más tarda?
7. **Shifter lento.** `BARREL_SHIFTER=0` y mide un programa con muchos `sll`/`srl`.
8. **Spike paso a paso.** Con `spike -d`, llega a `main`, avanza hasta la primera `mul` y
   comprueba el valor de los registros antes y después.
9. **Compara trazas a mano.** Corre `make clean && make TRACE=1 run`, abre las ondas y
   anota los primeros 15 valores de `cpu.reg_pc`. Luego
   `spike -l --log-commits --isa=rv32im_zicsr_zicntr -m0x80000000:0x10000 build/hello_spike.elf 2>&1 | grep "3 0x8" | head -15`
   y compara PC por PC (y el registro que escribe cada uno). Este es el principio de la
   co-simulación que automatiza `riscv-verilator-tests`. (Ojo: `asm_hello` no sirve para
   esto en Spike, porque escribe en `0x10000000`, que en Spike no existe.)

## 14. Problemas comunes

| Síntoma | Causa probable |
| --- | --- |
| `[tb] TIMEOUT` sin imprimir nada | El `.hex` no corresponde a `0x80000000` (linker script) o el core hizo un salto fuera de la RAM |
| `[tb] CPU TRAP` | Instrucción no soportada (¿compilaste con `-march` que incluye C o F?) o acceso desalineado |
| `BUS ERROR: read 0x...` | Puntero roto, pila desbordada o un periférico que no existe |
| Spike no imprime nada y no termina | Falta `.tohost` en el linker script o se compiló con `-DPLATFORM_SOC` |
| `spike: unrecognized option` | Versión distinta de Spike; usa la del script de instalación |
| `fib(30)` sale bien pero el ciclo no aparece en el desensamblado | El compilador lo calculó; usa `volatile` |

---

Siguiente paso: **[riscv-verilator-tests](https://github.com/hackko/riscv-verilator-tests)**,
donde este mismo tipo de SoC corre la suite oficial `riscv-tests` y se compara cada
instrucción contra Spike.
