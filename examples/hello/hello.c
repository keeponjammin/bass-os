// A frontend with everything Bass OS has for one: the screen, the buttons, sound,
// the battery, another frontend and switching off.
#include <SDL.h>
#include <SDL_ttf.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define SIZE 720 // the panel is square and never turns

static SDL_Renderer *renderer;
static TTF_Font *font;

static void text(int y, SDL_Color color, const char *s) {
	SDL_Surface *drawn = *s ? TTF_RenderUTF8_Blended(font, s, color) : NULL;
	if (!drawn)
		return;
	SDL_Texture *t = SDL_CreateTextureFromSurface(renderer, drawn);
	SDL_Rect to = {(SIZE - drawn->w) / 2, y - drawn->h / 2, drawn->w, drawn->h};
	SDL_RenderCopy(renderer, t, NULL, &to);
	SDL_DestroyTexture(t);
	SDL_FreeSurface(drawn);
}

static void first_line(const char *path, char *out, size_t len) {
	FILE *f = fopen(path, "r");
	if (!f || !fgets(out, (int)len, f))
		snprintf(out, len, "?");
	if (f)
		fclose(f);
	out[strcspn(out, "\n")] = 0;
}

static void beep(void) {
	static SDL_AudioDeviceID out;
	static Sint16 wave[48000 / 5 * 2];
	if (!out) {
		SDL_AudioSpec want = {.freq = 48000, .format = AUDIO_S16SYS, .channels = 2, .samples = 1024};
		out = SDL_OpenAudioDevice(NULL, 0, &want, NULL, 0);
		if (!out) {
			fprintf(stderr, "no sound: %s\n", SDL_GetError());
			return;
		}
		for (int i = 0; i < 48000 / 5; i++)
			wave[2 * i] = wave[2 * i + 1] =
				(Sint16)(6000 * sin(i * 440 * 2 * M_PI / 48000) * (1 - i / 9600.0));
		SDL_PauseAudioDevice(out, 0);
	}
	SDL_QueueAudio(out, wave, sizeof(wave));
}

int main(void) {
	static const char *const ITEMS[] = {"MAKE A SOUND", "ANOTHER FRONTEND", "SWITCH OFF"};
	const SDL_Color bright = {242, 242, 242, 255}, plain = {150, 150, 150, 255}, dim = {110, 110, 110, 255};

	if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_AUDIO | SDL_INIT_GAMECONTROLLER) || TTF_Init()) {
		fprintf(stderr, "SDL: %s\n", SDL_GetError());
		return 1;
	}
	SDL_ShowCursor(SDL_DISABLE);
	SDL_Window *window = SDL_CreateWindow("hello", 0, 0, SIZE, SIZE, SDL_WINDOW_FULLSCREEN);
	renderer = window ? SDL_CreateRenderer(window, -1, SDL_RENDERER_PRESENTVSYNC) : NULL;
	font = TTF_OpenFont("boot.ttf", 28);
	if (!renderer || !font) {
		fprintf(stderr, "no picture: %s\n", SDL_GetError());
		return 1;
	}
	SDL_RendererInfo info;
	SDL_GetRendererInfo(renderer, &info);
	printf("%s, %s\n", SDL_GetCurrentVideoDriver(), info.name);

	SDL_GameController *pad = NULL;
	char battery[32] = "?", line[128], button[32] = "";
	Uint32 looked = 0;
	int at = 0, shown = 0;
	for (;;) {
		SDL_Event e;
		while (SDL_PollEvent(&e)) {
			if (e.type == SDL_QUIT)
				return 0;
			if (e.type == SDL_CONTROLLERDEVICEADDED && !pad) {
				pad = SDL_GameControllerOpen(e.cdevice.which);
				printf("pad: %s\n", SDL_GameControllerName(pad));
			}
			if (e.type != SDL_CONTROLLERBUTTONDOWN)
				continue;
			snprintf(button, sizeof(button), "%s", SDL_GameControllerGetStringForButton(e.cbutton.button));
			if (e.cbutton.button == SDL_CONTROLLER_BUTTON_DPAD_UP)
				at = (at + 2) % 3;
			if (e.cbutton.button == SDL_CONTROLLER_BUTTON_DPAD_DOWN)
				at = (at + 1) % 3;
			if (e.cbutton.button != SDL_CONTROLLER_BUTTON_A)
				continue;
			if (at == 0)
				beep();
			if (at == 1 && system("bassos-frontend menu") == 0)
				return 0;
			if (at == 2 && system("bassos-off") == 0)
				return 0;
		}
		if (!looked || SDL_GetTicks() - looked > 5000) {
			looked = SDL_GetTicks() | 1;
			first_line("/sys/class/power_supply/battery/capacity", battery, sizeof(battery));
		}

		SDL_SetRenderDrawColor(renderer, 0, 0, 0, 255);
		SDL_RenderClear(renderer);
		const char *version = getenv("BASSOS_VERSION");
		snprintf(line, sizeof(line), "HELLO FROM BASS OS %s", version ? version : "");
		text(110, bright, line);
		snprintf(line, sizeof(line), "BATTERY %s%%", battery);
		text(160, dim, line);
		for (int i = 0; i < 3; i++)
			text(300 + i * 60, i == at ? bright : plain, ITEMS[i]);
		text(600, dim, button);
		for (int i = 0; i < 2 && pad; i++) {
			int x = SDL_GameControllerGetAxis(pad, i ? SDL_CONTROLLER_AXIS_RIGHTX : SDL_CONTROLLER_AXIS_LEFTX);
			int y = SDL_GameControllerGetAxis(pad, i ? SDL_CONTROLLER_AXIS_RIGHTY : SDL_CONTROLLER_AXIS_LEFTY);
			SDL_Rect dot = {(i ? 580 : 140) + x * 50 / 32768 - 6, 600 + y * 50 / 32768 - 6, 12, 12};
			SDL_SetRenderDrawColor(renderer, 200, 200, 200, 255);
			SDL_RenderFillRect(renderer, &dot);
		}
		SDL_RenderPresent(renderer);
		if (!shown) {
			shown = 1;
			close(open("/run/bassos-ready", O_WRONLY | O_CREAT | O_CLOEXEC, 0644));
			fflush(stdout);
		}
	}
}
