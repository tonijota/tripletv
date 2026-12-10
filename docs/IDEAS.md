# TripleTV: funcionalidades que faltan

Comparado con lo que ofrecen los reproductores IPTV más usados en Android TV y Windows
(TiviMate, IPTV Smarters, Sparkle, Kodi PVR), y con lo que ya tiene TripleTV.

## Hecho (diciembre 2026)

- ~~Guía de programación~~: ahora/después en canales y reproductor, y guía en rejilla de 4 h (pestaña Guía).
- ~~Reconexión automática del directo~~: FFmpeg reconecta solo; si el canal falla o se queda parado 20 s, se reabre hasta 5 veces.
- ~~Canal anterior y números de canal~~: «Mis números» (asignar desde la pulsación larga), teclear el número desde cualquier pantalla, botón y tecla de canal anterior.
- ~~Pantalla de inicio «Para ti»~~.
- ~~Siguiente episodio con cuenta atrás~~ (10 s).
- ~~Catálogo en caché en disco~~ (12 h; sin conexión usa la última copia).

## Prioridad alta (lo que más se echa en falta en uso diario)

1. **Guía de programación (EPG).** El panel Xtream ya la da (`get_short_epg` por canal y
   `xmltv.php` para la guía completa). Incluye:
   - "Ahora / A continuación" con barra de progreso en la lista de canales y en el reproductor.
   - Una guía en rejilla (canales × horas) navegable con el mando.
   - Recordatorios ("avísame cuando empiece").
2. **Reconexión automática del directo.** Si el stream se corta, hoy aparece un error. mpv puede
   reintentar solo (`stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5`), y la app
   puede reabrir el canal tras varios fallos seguidos, avisando con un mensaje discreto.
3. **Canal anterior y número de canal con el mando.** Un botón para volver al último canal y las
   teclas 0-9 para teclear el número de canal, como en un decodificador.
4. **Pantalla de inicio "Para ti".** Filas de *Seguir viendo*, *Ver luego*, *Recién añadidas* y
   *Mejor valoradas (IMDb)* nada más abrir, en vez de entrar directamente en Directo.
5. **Siguiente episodio con cuenta atrás.** Al acabar un episodio, una tarjeta "Siguiente episodio en
   10 s" con opción de cancelar (hoy salta directamente).
6. **Catálogo en caché en disco** (pendiente del análisis de rendimiento). Arranque y búsquedas
   instantáneas, con actualización en segundo plano.

## Prioridad media

7. **Catch-up / timeshift.** Ver programas ya emitidos en los canales que lo permiten (`tv_archive` en
   Xtream). Se combina con la EPG: "ver desde el principio".
8. **Formato de imagen.** 16:9, 4:3, zoom (recortar bandas) y estirar. Útil en IPTV, donde abundan las
   emisiones mal etiquetadas. mpv: `video-aspect-override` y `panscan`.
9. **Control parental.** PIN para categorías marcadas (o detectadas como adultas) y para los ajustes.
10. **Información técnica del stream.** Códec, resolución, fps, bitrate y pistas, para entender por qué
    algo va mal.
11. **Temporizador de apagado** y **velocidad de reproducción** (0,75×–2×).
12. **Aviso de caducidad de la cuenta** Xtream (el panel da `exp_date`): X días antes.

## Prioridad baja / más adelante

13. **Grabar** un directo o programar grabaciones a disco (mpv `stream-record`; sobre todo en Windows).
14. **Imagen en imagen (PiP)** en Android TV para seguir viendo mientras navegas.
15. **Actualizaciones de la app** sin Play Store: comprobar una versión nueva (por ejemplo en GitHub
    Releases) y ofrecer descargar el APK.
16. **Perfiles de usuario** dentro de una misma lista (historial y favoritos separados por persona).
17. **Listas M3U** además de Xtream.

## Deuda técnica conocida

- `package:flutter/material.dart` está marcado como obsoleto en Flutter 3.47+: migrar a
  `package:material_ui` cuando sea estable.
- En Android el vídeo se pinta en una `SurfaceView` propia (`android_video_surface.dart` +
  `MainActivity.kt`) porque la textura de media_kit sale en negro en la Shield con Flutter 3.50.
  Si media_kit lo corrige, se podría volver a su salida estándar.
- El APK va firmado con la clave de depuración: para publicarlo hace falta una clave propia.
- El libmpv de media_kit no incluye filtros de audio de FFmpeg (ver `player_screen.dart`, salida de
  audio): voz realzada y modo noche usan alternativas sin filtros.
