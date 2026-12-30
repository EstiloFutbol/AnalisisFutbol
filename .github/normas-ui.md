# Normas de interfaz

Para todo lo que se ve en pantalla: apps, webs, el tema de Ghost y la página del despacho.
El original está en `centro-de-mando/normas/ui.md`. En cada repo hay una copia en `.github/normas-ui.md`: no la
cambies ahí, cámbiala en el original.

## Las normas
1. **Sin bordes de color a la izquierda.** No uses `border-left` (ni sombras o barras que lo imiten) para marcar
   tipo o estado en tarjetas, avisos, citas o filas. Si hay que marcar algo, basta con el texto o un icono pequeño.
2. **Sin texto de más.** Cada pantalla dice lo justo para entenderla y actuar. Quita subtítulos que repiten el
   título, explicaciones de lo obvio («Aquí puedes…») y ayudas fijas. Si hace falta ayuda, va en el estado vacío o
   en un tooltip.
3. **Nada dentro de nada.** Un modal no abre otro modal: cambia su contenido o lleva a otra página. Como mucho un
   nivel de tarjeta: dentro de una tarjeta no van más tarjetas ni cajas con borde. Para agrupar, usa espacio y un
   título.
4. **Textos planos.** Frases cortas, como se habla. Sin mayúsculas para enfatizar, sin exclamaciones, sin emojis
   de adorno y sin jerga técnica. Botones con un verbo claro: «Guardar», «Borrar receta».
5. **Badges solo por excepción.** Un badge, chip o contador solo si avisa de algo que hay que ver: un error, algo
   pendiente o algo nuevo. No para datos que ya se leen en la fila (categoría, fecha, estado normal). Si todo
   lleva badge, ninguno destaca.
6. **Nunca layout shift.** Nada se mueve al cargar ni al usar la pantalla:
   - Reserva el sitio de lo que carga (alto fijo o esqueleto del mismo tamaño). Imágenes con `width`/`height` o
     `aspect-ratio`.
   - Mensajes y errores tienen su sitio reservado o van superpuestos: no empujan el contenido.
   - Hover y foco no cambian tamaños ni grosores: cambia el color o usa `outline`.
   - Un spinner va dentro del botón sin cambiar su ancho.
   - Nunca aparece nada encima de lo que se está a punto de tocar.
7. **Filas enteras clicables.** Si una fila o tarjeta lleva a algún sitio, toda ella es el objetivo, no solo el
   título o una flecha: un `<a>` o `<button>` que ocupa la fila (no un `div` con `onClick`), con hover y foco en
   toda la fila y accesible con teclado. Si la fila tiene acciones propias (borrar, marcar), van aparte y no
   disparan la navegación.

## Cómo se aplican
- **Desarrolladora**: en todo cambio que toque la interfaz, repasa las 7 antes de terminar. Si alguna no se puede
  cumplir, dilo en el comentario final y por qué. Lo que ya existe y no las cumple no se arregla de paso (cambio
  mínimo): apúntalo en `riesgos` como idea.
- **Revisor**: señala como hallazgo lo que el cambio de la PR haga contra estas normas, con archivo y línea.
- **Sesiones de Claude Code** (por ejemplo, la página del despacho): las mismas normas.
