# Skyrim Together But Better - instalador (scripts)

Scripts de instalacion / desinstalacion para clientes Windows del
servidor **Skyrim Together But Better** del grupo.

Este repositorio contiene **solo la logica** (`.cmd` / `.ps1` / textos).
**No** incluye mods de Nexus ni SKSE (no redistribuibles aqui).

## Contenido

| Fichero | Uso |
|---------|-----|
| `Install.cmd` | Lanza el instalador |
| `Install-SkyrimTogetherButBetter.ps1` | Instala Address Library + Reborn + But Better, ajusta `Skyrim.ini`, accesos directos |
| `Uninstall.cmd` | Lanza el desinstalador |
| `Uninstall-SkyrimTogetherButBetter.ps1` | Quita Reborn + But Better y restaura respawn vanilla en `Skyrim.ini` |
| `LEEME.txt` | Instrucciones cortas para el usuario final |
| `mods/README.txt` | Que zips debe haber en `mods\` al empaquetar |

## Uso rapido (usuario final)

1. Tener los zips en `mods\` (ver `mods/README.txt`) y SKSE ya descargado.
2. Ejecutar `Install.cmd` (aceptar UAC si sale).
3. Seguir la consola; arrancar con el acceso directo **Skyrim Together But Better**.

Conexion del grupo (But Better):

```text
vps-d8130562.vps.ovh.net:10588
```

## Que hace el instalador (resumen)

- Detecta Skyrim SE (Steam) y pide admin si esta en Program Files.
- Si falta SKSE: dialogo para elegir el `.zip`/`.7z` (no abre navegador).
- Instala de forma idempotente: Address Library, Reborn base, add-on But Better.
- Ajusta `Documentos\My Games\Skyrim Special Edition\Skyrim.ini`:
  - `iHoursToRespawnCell=60`
  - `iHoursToRespawnCellCleared=60`
  - (~3 h reales con `uTimeScale=20` en el server; **afecta tambien al singleplayer**)
- Crea solo el acceso directo de But Better (elimina el de Reborn si existia).
- Escribe log en `logs\install-log-*.txt`.

But Better es un **add-on**: necesita Reborn instalado debajo; el protocolo
no es compatible con servers Reborn oficiales.

## Desinstalacion

`Uninstall.cmd` (confirmar con `SI`):

- Elimina Reborn + But Better, plugins y accesos directos.
- Restaura respawn vanilla (`240` / `720`) en `Skyrim.ini`.
- **No** quita SKSE ni Address Library.

## Para quien hace un launcher encima

1. Clona o haz `git pull` de este repo para pillar cambios de scripts.
2. Descarga tu mismo los zips de mods y colocalos en `mods\` al generar el paquete.
3. No rehostees SKSE; enlace oficial / Nexus (build Steam 2.3.1 para juego 1.7.104).

## Requisitos de juego (referencia)

- Skyrim Special Edition Steam **1.7.104**
- SKSE64 **2.3.1** (Steam / Anniversary en Nexus)
- Mismos scripts en todos los clientes del grupo

## Licencia / redistribucion

Los scripts de este repo son para uso interno del grupo.
Los mods (Tilted / Nexus / SKSE) siguen las licencias de sus autores:
este repo **no** los redistribuye.
