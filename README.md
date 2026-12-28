# InView

Only run client code for things the player can see. For Roblox, in strict Luau.

Roblox already skips drawing what is off screen. It doesn't skip your code: the loop that spins a coin, sways a tree or animates a crowd costs the same when nobody is looking at it. InView runs that code only while its object is on screen, and less often when it is far away.

```lua
local InView = require(ReplicatedStorage.InView)

InView.bind(coin, {
	maxDistance = 300,
	update = function(dt)
		coin.CFrame *= CFrame.Angles(0, dt * 2, 0)
	end,
})
```

## Install

Copy the `src` folder into your game as a ModuleScript called `InView`, with `Frustum` as a ModuleScript inside it. With Rojo, point your project at this repo's `src`.

Use it from the client (a LocalScript). The server has no camera.

## API

### `InView.bind(target, options) -> unbind`

Ties code to an object. `target` is a BasePart, Model, Attachment, Vector3, or a function that returns a Vector3. Call the returned function to untie it. Destroying the object unties it too.

| Option | What it does | Default |
| --- | --- | --- |
| `update(dt)` | Runs while in view. `dt` is the time since its own last run | |
| `shown()` | Came into view | |
| `hidden()` | Went out of view | |
| `radius` | Size of the object, in studs | Measured for parts and models, otherwise 0 |
| `maxDistance` | Further than this counts as out of view | No limit |
| `fullRateDistance` | `update` runs every frame up to here | A quarter of `maxDistance` |
| `minRate` | Runs per second at `maxDistance` | 10 |

Use `shown` and `hidden` for things you switch on and off, such as particles, lights or a looping animation:

```lua
InView.bind(campfire, {
	maxDistance = 200,
	shown = function() smoke.Enabled = true end,
	hidden = function() smoke.Enabled = false end,
})
```

`hidden` only fires after something was shown, so start with things switched off.

### `InView.point(position, radius?) -> boolean`

Is this ball on screen right now?

### `InView.box(cframe, size) -> boolean`

The same for a box. It tests the ball around it.

### `InView.stats() -> { bound, visible }`

How many things are bound and how many are in view, for a debug label.

## Good to know

- **It doesn't know about walls.** Something behind a building but in front of the camera counts as in view.
- **It is a little generous.** The test is slightly wider than the screen, and wider still while the camera turns quickly, so things don't pop in at the edge.
- **Moving things:** a model's size is measured once, when you bind it. If it grows later, set `radius` yourself.
- **Don't yield in callbacks.** They run inside one shared loop. Use `task.spawn` if you need to wait.
- **Errors:** a callback that errors is unbound with a warning. The others carry on.

## Tests

The tests run outside Roblox with [Lune](https://github.com/lune-org/lune):

```sh
lune run tests/run
```

## Licence

MIT
