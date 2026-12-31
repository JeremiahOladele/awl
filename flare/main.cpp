// Flare: awl's browser. The window is all QML (Flare.qml and its parts next to this file); this
// file starts Qt's web engine and gives the QML a few things it can't do alone, as the singleton
// `Native` (import Flare.Native):
//  - reading and writing Flare's own files (the session, settings, downloads list)
//  - the ad blocker: requests to known ad and tracker hosts are dropped before they load
//  - performance limits: Flare runs in its own systemd scope, so memory and processor caps
//    can be changed while it runs (systemctl --user set-property)
//  - watching awl's mode file, so game mode can lower the limits
//  - installing Chrome extensions (.crx from the Chrome Web Store, .zip or a folder)
//  - one Flare at a time: starting it again hands the address to the open window
//  - saved passwords, kept in the system keyring (the Secret Service: KWallet here), never in a file
//  - what plays, for the desktop: while a page has music or a video, Flare is a media player on the
//    session bus (MPRIS), so awl's island and Media tab show it and can play, pause, skip and seek.
//    Its music is one player and each tab that plays another, so they can be told apart
//  - awl's built-in Spotify and YouTube Music (MusicHost.qml): their sites live here, signed in with
//    Flare's profile; awl talks to them over $XDG_RUNTIME_DIR/flare-music.sock (a line of JSON each
//    way) and Flare lays the site over awl's top panel when it's to be seen, as a layer surface.
//    `flare --music` starts Flare for that alone, with no browser window until one is asked for.
//  - web apps: a site installed from its page is a shortcut in the Start menu (awl-web-*.desktop, which
//    is all there is to it) that runs `flare --app=ID`: the site in a window of its own (WebApp.qml),
//    with its own app id, so the dock and the Start menu see an app of its own. They are windows of the
//    one Flare: two can't share a profile, and this way you're signed in there as you are in Flare.
// Build: ./build.sh
#undef signals
#include <libsecret/secret.h>
#include <QGuiApplication>
#include <QClipboard>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QtWebEngineQuick/qtwebenginequickglobal.h>
#include <QtWebEngineQuick/qquickwebengineprofile.h>
#include <QWebEngineUrlRequestInterceptor>
#include <QWebEngineExtensionManager>
#include <QWebEngineExtensionInfo>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QLocalServer>
#include <QLocalSocket>
#include <QFileSystemWatcher>
#include <QStandardPaths>
#include <QSaveFile>
#include <QProcess>
#include <QRandomGenerator>
#include <QDir>
#include <QFile>
#include <QBuffer>
#include <QCryptographicHash>
#include <QImageReader>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPainter>
#include <QPainterPath>
#include <QFileInfo>
#include <QMutex>
#include <QSet>
#include <QHash>
#include <QUrl>
#include <QThread>
#include <QRegularExpression>
#include <QElapsedTimer>
#include <QQuickWindow>
#include <QScreen>
#include <QVersionNumber>
#include <LayerShellQt/window.h>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusAbstractAdaptor>
#include <atomic>
#include <algorithm>
#include <functional>
#include <cmath>
#include <unistd.h>

// Hosts that serve ads or track you across sites. A request to one of these (or a subdomain of
// one) is dropped unless it is the page itself. More can be added in ~/.local/share/flare/blocklist.txt,
// one host per line (hosts-file lines and "||host^" lines also work).
static const char *kBuiltIn[] = {
	"doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com",
	"googletagmanager.com", "googletagservices.com", "adservice.google.com", "pagead2.googlesyndication.com",
	"adsystem.amazon.com", "amazon-adsystem.com", "adnxs.com", "adsrvr.org", "advertising.com",
	"criteo.com", "criteo.net", "taboola.com", "outbrain.com", "outbrainimg.com", "revcontent.com",
	"mgid.com", "zemanta.com", "pubmatic.com", "rubiconproject.com", "openx.net", "casalemedia.com",
	"indexww.com", "smartadserver.com", "teads.tv", "media.net", "adform.net", "adition.com",
	"yieldmo.com", "sharethrough.com", "triplelift.com", "3lift.com", "33across.com", "gumgum.com",
	"spotxchange.com", "spotx.tv", "springserve.com", "lijit.com", "sovrn.com", "contextweb.com",
	"bidswitch.net", "adsafeprotected.com", "moatads.com", "doubleverify.com", "serving-sys.com",
	"flashtalking.com", "innovid.com", "mathtag.com", "turn.com", "bluekai.com", "demdex.net",
	"everesttech.net", "omtrdc.net", "krxd.net", "exelator.com", "eyeota.net", "crwdcntrl.net",
	"rlcdn.com", "agkn.com", "tapad.com", "adroll.com", "quantserve.com", "quantcount.com",
	"scorecardresearch.com", "chartbeat.com", "chartbeat.net", "hotjar.com", "mouseflow.com",
	"fullstory.com", "crazyegg.com", "luckyorange.com", "clarity.ms", "mixpanel.com",
	"segment.io", "segment.com", "amplitude.com", "heap.io", "heapanalytics.com", "newrelic.com",
	"nr-data.net", "branch.io", "app-measurement.com", "facebook.net", "connect.facebook.net",
	"ads-twitter.com", "ads.linkedin.com", "px.ads.linkedin.com", "analytics.tiktok.com",
	"ads.tiktok.com", "ads.yahoo.com", "advertising.yahoo.com", "gemini.yahoo.com",
	"ads.reddit.com", "events.redditmedia.com", "bat.bing.com", "ads.pinterest.com",
	"ct.pinterest.com", "adcolony.com", "applovin.com", "unityads.unity3d.com", "chartboost.com",
	"inmobi.com", "vungle.com", "propellerads.com", "popads.net", "popcash.net", "adsterra.com",
	"exoclick.com", "juicyads.com", "trafficjunky.net", "hilltopads.net", "clickadu.com",
	"adcash.com", "admaven.com", "onclickads.net", "zedo.com", "infolinks.com", "kontera.com",
	"buysellads.com", "carbonads.net", "adzerk.net", "adtech.de", "adblade.com", "undertone.com",
	"yieldlab.net", "stickyadstv.com", "sitescout.com", "simpli.fi", "steelhousemedia.com",
	"onaudience.com", "permutive.com", "permutive.app", "id5-sync.com", "liadm.com",
	"adhigh.net", "adkernel.com", "adlightning.com", "admixer.net",
	"adpushup.com", "adthrive.com", "ezoic.net", "ezodn.com", "mediavine.com", "monumetric.com",
	"freestar.com", "pbxai.com", "primis.tech", "connatix.com", "vidazoo.com", "anyclip.com",
	"ad.gt", "ads.pubmatic.com", "hb.adscale.de", "adscale.de", "imasdk.googleapis.com", "s.innovid.com", "ib.adnxs.com", "secure.adnxs.com",
	nullptr
};

class Blocker : public QWebEngineUrlRequestInterceptor {
	Q_OBJECT
public:
	std::atomic<bool> on { true };
	QSet<QString> hosts;
	QSet<QString> allow;
	QMutex m;
	void interceptRequest(QWebEngineUrlRequestInfo &info) override {
		if (!on || info.resourceType() == QWebEngineUrlRequestInfo::ResourceTypeMainFrame) return;
		const QString first = info.firstPartyUrl().host();
		QString h = info.requestUrl().host();
		QMutexLocker l(&m);
		if (allow.contains(first)) return;
		while (!h.isEmpty()) {
			if (hosts.contains(h)) {
				info.block(true);
				l.unlock();
				emit blocked(first);
				return;
			}
			const int i = h.indexOf('.');
			if (i < 0) break;
			h = h.mid(i + 1);
		}
	}
signals:
	void blocked(const QString &firstParty);
};

// How Flare's logins are filed in the keyring: one item per site and user name.
static const SecretSchema *loginSchema() {
	static const SecretSchema schema = {
		"org.awl.Flare.Login", SECRET_SCHEMA_NONE,
		{ { "app", SECRET_SCHEMA_ATTRIBUTE_STRING }, { "host", SECRET_SCHEMA_ATTRIBUTE_STRING },
		  { "user", SECRET_SCHEMA_ATTRIBUTE_STRING }, { nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING } },
		0, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr
	};
	return &schema;
}

// ---- What plays, for the desktop (MPRIS: org.mpris.MediaPlayer2.flare.NAME) ----
// The QML (MediaWatch.qml) tells what each player has, with Native.mediaState; the desktop's asks come
// back as Native.mediaCommand. A player is only on the bus while it has something. Each has its own
// connection to the bus: they all have to be at the same path there.
class Mpris : public QObject {
	Q_OBJECT
public:
	Mpris(const QString &name, const QString &identity, QObject *parent);
	~Mpris() override;
	const QString name, identity;
	QString entry = "awl-flare"; // whose it is: Flare, or a web app
	QDBusConnection bus;

	void update(const QVariantMap &s) {
		if (!s.value("has").toBool()) { hide(); return; }
		QVariantMap changed;
		const bool nowPlaying = s.value("playing").toBool();
		double len = s.value("length").toDouble();
		const double pos = s.value("position").toDouble();
		// the song: its title and artist (not the page's address, which changes while browsing the
		// site: that made a new song of it, and a seek asked for the "old" one was turned down)
		const QString key = s.value("title").toString() + '\n' + s.value("artist").toString();
		const bool newTrack = key != trackKey;
		if (newTrack) { trackKey = key; track += 1; knownLength = 0; }
		// A page starting the same song over (repeat) may load it again, with no length for a moment:
		// it keeps the one it had, so the desktop doesn't take it for another song
		if (len > 0) knownLength = len; else len = knownLength;
		QVariantMap m;
		m["mpris:trackid"] = QVariant::fromValue(QDBusObjectPath("/org/awl/flare/track/" + QString::number(track)));
		m["xesam:title"] = s.value("title").toString();
		m["xesam:artist"] = QStringList { s.value("artist").toString() };
		if (!s.value("album").toString().isEmpty()) m["xesam:album"] = s.value("album").toString();
		if (!s.value("art").toString().isEmpty()) m["mpris:artUrl"] = s.value("art").toString();
		if (!s.value("url").toString().isEmpty()) m["xesam:url"] = s.value("url").toString();
		if (len > 0) m["mpris:length"] = qlonglong(len * 1e6);
		if (m != meta) { meta = m; changed["Metadata"] = meta; }
		// a jump the desktop wouldn't expect, such as the song starting over: tell it (Seeked), not
		// just the new place (the desktop counts on from where it was told it was)
		const double expected = position() / 1e6;
		// Just after a seek asked from the desktop, the page may still say the old place for a moment:
		// the place asked for is kept until the page gets there (or 3 s go by), so the desktop doesn't
		// jump back to where it was.
		double at = pos;
		if (seekTo >= 0) {
			if (!newTrack && seekWhen.isValid() && seekWhen.elapsed() < 3000 && std::abs(pos - seekTo - seekWhen.elapsed() / 1000.0 * (playing ? 1 : 0)) > 1.5)
				at = expected;
			else
				seekTo = -1;
		}
		// a new song starts at its own beginning: the desktop is told (Seeked), or it would count on
		// from where the last one ended and show the end of this one
		const bool jumped = shown && (newTrack || std::abs(at - expected) > 1.5);
		posUs = qlonglong(at * 1e6);
		since.restart();
		if (nowPlaying != playing || !shown) { playing = nowPlaying; changed["PlaybackStatus"] = status(); }
		auto flag = [&](bool &have, const char *name, bool now) { if (have != now || !shown) { have = now; changed[name] = now; } };
		flag(canNext, "CanGoNext", s.value("canNext").toBool());
		flag(canPrev, "CanGoPrevious", s.value("canPrev").toBool());
		flag(canSeek, "CanSeek", s.value("canSeek").toBool());
		// Repeat (None, Track or Playlist) and shuffle, as the page has them
		const QString lp = s.value("loop").toString();
		if ((lp == "None" || lp == "Track" || lp == "Playlist") && (lp != loop || !shown)) { loop = lp; changed["LoopStatus"] = loop; }
		flag(shuffle, "Shuffle", s.value("shuffle").toBool());
		const double vol = s.value("volume", 1.0).toDouble();
		if (std::abs(vol - volume) > 0.005 || !shown) { volume = vol; changed["Volume"] = volume; }
		if (!shown) {
			shown = bus.registerService(service());
			return; // asked for whole when it appears
		}
		tell(changed);
		if (jumped) emit seeked(posUs);
	}
	// A seek asked from the desktop: the place is taken at once, and kept while the page gets there
	void seek(double to) {
		const qlonglong len = meta.value("mpris:length").toLongLong();
		to = std::max(0.0, len > 0 ? std::min(to, len / 1e6) : to);
		seekTo = to;
		seekWhen.restart();
		posUs = qlonglong(to * 1e6);
		since.restart();
		emit seeked(posUs);
		emit command("seek", to);
	}
	// Asked from the desktop: shown at once, then done in the page (MediaWatch.qml)
	void setLoop(const QString &v) {
		if (v != "None" && v != "Track" && v != "Playlist") return;
		loop = v;
		tell({ { "LoopStatus", loop } });
		emit command("loop", v == "None" ? 0 : v == "Track" ? 1 : 2);
	}
	void setShuffle(bool v) {
		shuffle = v;
		tell({ { "Shuffle", shuffle } });
		emit command("shuffle", v ? 1 : 0);
	}
	void tell(const QVariantMap &changed) {
		if (changed.isEmpty() || !shown) return;
		QDBusMessage sig = QDBusMessage::createSignal("/org/mpris/MediaPlayer2", "org.freedesktop.DBus.Properties", "PropertiesChanged");
		sig << QString("org.mpris.MediaPlayer2.Player") << changed << QStringList();
		bus.send(sig);
	}
	QString service() const { return "org.mpris.MediaPlayer2.flare." + name; }
	void hide() {
		if (!shown) return;
		bus.unregisterService(service());
		shown = false;
	}
	qlonglong position() const {
		qlonglong p = posUs + (playing ? since.elapsed() * 1000 : 0);
		const qlonglong len = meta.value("mpris:length").toLongLong();
		return len > 0 ? std::min(p, len) : p;
	}
	QString status() const { return !shown && meta.isEmpty() ? "Stopped" : playing ? "Playing" : "Paused"; }
	QString trackId() const { return meta.value("mpris:trackid").value<QDBusObjectPath>().path(); }

	QVariantMap meta;
	bool playing = false, canNext = false, canPrev = false, canSeek = false, shuffle = false;
	QString loop = "None";
	double volume = 1.0;
signals:
	void command(const QString &what, double arg);
	void seeked(qlonglong position);
private:
	bool shown = false;
	QString trackKey;
	int track = 0;
	qlonglong posUs = 0;
	double knownLength = 0;
	QElapsedTimer since;
	double seekTo = -1;
	QElapsedTimer seekWhen;
};

class MprisRoot : public QDBusAbstractAdaptor {
	Q_OBJECT
	Q_CLASSINFO("D-Bus Interface", "org.mpris.MediaPlayer2")
	Q_PROPERTY(bool CanQuit READ no)
	Q_PROPERTY(bool CanRaise READ yes)
	Q_PROPERTY(bool HasTrackList READ no)
	Q_PROPERTY(QString Identity READ identity)
	Q_PROPERTY(QString DesktopEntry READ desktopEntry)
	Q_PROPERTY(QStringList SupportedUriSchemes READ none)
	Q_PROPERTY(QStringList SupportedMimeTypes READ none)
public:
	explicit MprisRoot(Mpris *m) : QDBusAbstractAdaptor(m), m(m) {}
	bool no() const { return false; }
	bool yes() const { return true; }
	QString identity() const { return m->identity; }
	QString desktopEntry() const { return m->entry; }
	QStringList none() const { return {}; }
public slots:
	void Raise() { emit m->command("raise", 0); }
	void Quit() {}
private:
	Mpris *m;
};

class MprisPlayer : public QDBusAbstractAdaptor {
	Q_OBJECT
	Q_CLASSINFO("D-Bus Interface", "org.mpris.MediaPlayer2.Player")
	Q_PROPERTY(QString PlaybackStatus READ status)
	Q_PROPERTY(double Rate READ one WRITE setRate)
	Q_PROPERTY(QVariantMap Metadata READ metadata)
	Q_PROPERTY(qlonglong Position READ position)
	Q_PROPERTY(double MinimumRate READ one)
	Q_PROPERTY(double MaximumRate READ one)
	Q_PROPERTY(bool CanGoNext READ canNext)
	Q_PROPERTY(bool CanGoPrevious READ canPrev)
	Q_PROPERTY(bool CanPlay READ yes)
	Q_PROPERTY(bool CanPause READ yes)
	Q_PROPERTY(bool CanSeek READ canSeek)
	Q_PROPERTY(bool CanControl READ yes)
	Q_PROPERTY(double Volume READ volume WRITE setVolume)
	Q_PROPERTY(QString LoopStatus READ loopStatus WRITE setLoopStatus)
	Q_PROPERTY(bool Shuffle READ shuffle WRITE setShuffle)
public:
	explicit MprisPlayer(Mpris *m) : QDBusAbstractAdaptor(m), m(m) { connect(m, &Mpris::seeked, this, &MprisPlayer::Seeked); }
	QString status() const { return m->status(); }
	double one() const { return 1.0; }
	void setRate(double) {}
	QVariantMap metadata() const { return m->meta; }
	qlonglong position() const { return m->position(); }
	bool canNext() const { return m->canNext; }
	bool canPrev() const { return m->canPrev; }
	bool canSeek() const { return m->canSeek; }
	bool yes() const { return true; }
	double volume() const { return m->volume; }
	void setVolume(double v) { m->volume = std::clamp(v, 0.0, 1.0); emit m->command("volume", m->volume); }
	QString loopStatus() const { return m->loop; }
	void setLoopStatus(const QString &v) { m->setLoop(v); }
	bool shuffle() const { return m->shuffle; }
	void setShuffle(bool v) { m->setShuffle(v); }
public slots:
	void Next() { emit m->command("next", 0); }
	void Previous() { emit m->command("previous", 0); }
	void Pause() { emit m->command("pause", 0); }
	void PlayPause() { emit m->command("playpause", 0); }
	void Stop() { emit m->command("pause", 0); }
	void Play() { emit m->command("play", 0); }
	void Seek(qlonglong offset) { m->seek(std::max<qlonglong>(0, m->position() + offset) / 1e6); }
	void SetPosition(const QDBusObjectPath &track, qlonglong at) {
		if (track.path() == m->trackId() && at >= 0) m->seek(at / 1e6);
	}
	void OpenUri(const QString &) {}
signals:
	void Seeked(qlonglong Position);
private:
	Mpris *m;
};

static QDBusConnection playerBus() {
	static int made = 0; // never the same name twice: one going away mustn't close the next one's
	return QDBusConnection::connectToBus(QDBusConnection::SessionBus, "flare-player-" + QString::number(++made));
}

Mpris::Mpris(const QString &name, const QString &identity, QObject *parent)
	: QObject(parent), name(name), identity(identity), bus(playerBus()) {
	new MprisRoot(this);
	new MprisPlayer(this);
	since.start();
	bus.registerObject("/org/mpris/MediaPlayer2", this);
}
Mpris::~Mpris() {
	hide();
	bus.unregisterObject("/org/mpris/MediaPlayer2");
	QDBusConnection::disconnectFromBus(bus.name());
}

class Native : public QObject {
	Q_OBJECT
	Q_PROPERTY(QString dataDir READ dataDir CONSTANT)
	Q_PROPERTY(QString home READ home CONSTANT)
	Q_PROPERTY(bool scoped READ scoped CONSTANT)
	Q_PROPERTY(bool adsOn READ adsOn WRITE setAdsOn NOTIFY adsOnChanged)
	Q_PROPERTY(int blockedTotal READ blockedTotal NOTIFY blockedChanged)
	Q_PROPERTY(int pid READ pid CONSTANT)
	Q_PROPERTY(bool background READ background CONSTANT) // started for awl's music (flare --music) or a web app (--app=ID) alone
	Q_PROPERTY(QString keyringError READ keyringError NOTIFY loginsChanged)
public:
	Native() {
		blocker = new Blocker;
		blocker->setParent(this);
		for (int i = 0; kBuiltIn[i]; ++i) blocker->hosts.insert(QString::fromLatin1(kBuiltIn[i]));
		QFile extra(dataDir() + "/blocklist.txt");
		if (extra.open(QIODevice::ReadOnly)) {
			while (!extra.atEnd()) {
				QString l = QString::fromUtf8(extra.readLine()).trimmed();
				if (l.isEmpty() || l.startsWith('#') || l.startsWith('!')) continue;
				if (l.startsWith("||")) { l = l.mid(2); const int e = l.indexOf('^'); if (e > 0) l = l.left(e); else continue; }
				else if (l.contains(' ') || l.contains('\t')) l = l.split(QRegularExpression("\\s+")).value(1);
				if (!l.isEmpty() && !l.contains('/') && !l.contains('*')) blocker->hosts.insert(l.toLower());
			}
		}
		connect(blocker, &Blocker::blocked, this, [this](const QString &h) {
			counts[h] += 1;
			total += 1;
			emit blockedChanged(h);
		}, Qt::QueuedConnection);
		connect(&watcher, &QFileSystemWatcher::fileChanged, this, [this](const QString &p) {
			if (!watcher.files().contains(p) && QFile::exists(p)) watcher.addPath(p); // replaced by a rename
			emit fileChanged(p);
		});
		QDir().mkpath(dataDir());
		QDir().mkpath(appsDir());
		watcher.addPath(appsDir()); // one taken out of the Start menu there
		connect(&watcher, &QFileSystemWatcher::directoryChanged, this, [this] { emit webAppsChanged(); });
	}
	// What a player has (MediaWatch.qml): { has, playing, title, artist, album, art, url, length,
	// position (seconds), canNext, canPrev, canSeek, loop (None, Track, Playlist), shuffle }. name: what
	// it's called on the bus (letters, digits and _); identity: what it's called to you; entry: the web
	// app it is, if one. has false takes it off the bus.
	Q_INVOKABLE void mediaState(const QString &name, const QString &identity, const QVariantMap &s) {
		Mpris *p = players.value(name);
		if (!s.value("has").toBool()) {
			if (!p) return;
			players.remove(name);
			p->hide();
			p->deleteLater();
			return;
		}
		if (!p) {
			p = new Mpris(name, identity, this);
			if (isWebApp(s.value("entry").toString())) p->entry = s.value("entry").toString();
			players.insert(name, p);
			connect(p, &Mpris::command, this, [this, name](const QString &what, double arg) { emit mediaCommand(name, what, arg); });
		}
		p->update(s);
	}
	QHash<QString, Mpris *> players;

	QString dataDir() const { return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + "/flare"; }
	QString home() const { return QDir::homePath(); }
	bool scoped() const { return !qEnvironmentVariableIsEmpty("FLARE_SCOPE"); }
	bool background() const { return bg; }
	bool bg = false;

	// ---- awl's music (MusicHost.qml) ----
	// A line from awl, as is; and one to it (every awl connected: one per running shell).
	QList<QLocalSocket *> musicClients;
	Q_INVOKABLE void musicSend(const QString &line) {
		const QByteArray b = line.toUtf8() + '\n';
		for (QLocalSocket *c : musicClients) c->write(b);
	}
	Q_INVOKABLE int musicListeners() const { return int(musicClients.size()); }
	// Shows `window` as a layer surface over everything (awl's border included) at x, y on the named
	// screen (its own coordinates, as awl's are), width × height. Called again, it moves and resizes.
	Q_INVOKABLE void place(QObject *object, const QString &screenName, int x, int y, int width, int height) {
		auto *w = qobject_cast<QQuickWindow *>(object);
		if (!w) return;
		auto *lw = LayerShellQt::Window::get(w);
		if (!layered.contains(w)) {
			layered.insert(w);
			w->installEventFilter(this); // the cursor coming and going (musicHover)
			lw->setLayer(LayerShellQt::Window::LayerOverlay);
			lw->setAnchors(LayerShellQt::Window::Anchors(LayerShellQt::Window::AnchorTop | LayerShellQt::Window::AnchorLeft));
			lw->setExclusiveZone(-1);
			lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
			lw->setScope("flare-music");
			lw->setWantsToBeOnActiveScreen(false);
		}
		QScreen *target = nullptr;
		for (QScreen *sc : QGuiApplication::screens()) if (sc->name() == screenName) target = sc;
		if (!target) target = QGuiApplication::primaryScreen();
		if (w->isVisible() && lw->screen() != target) w->hide(); // to another screen: a new surface
		lw->setScreen(target);
		w->setScreen(target);
		lw->setMargins(QMargins(x, y, 0, 0));
		lw->setDesiredSize(QSize(width, height));
		w->resize(width, height);
		if (!w->isVisible()) w->show();
	}
	QSet<QQuickWindow *> layered;
	// Tells (reappeared) when a window that was out of sight, minimized or on another workspace, can be
	// seen again: the web engine has let go of the page's picture by then, and a page where nothing
	// moves stayed black.
	Q_INVOKABLE void watchSight(QObject *object) {
		if (auto *w = qobject_cast<QQuickWindow *>(object)) {
			sight.insert(w, w->isExposed());
			w->installEventFilter(this);
			connect(w, &QObject::destroyed, this, [this](QObject *gone) { sight.remove(gone); });
		}
	}
	QHash<QObject *, bool> sight;
	bool eventFilter(QObject *o, QEvent *e) override {
		if (e->type() == QEvent::Expose && sight.contains(o)) {
			const bool seen = static_cast<QQuickWindow *>(o)->isExposed();
			if (seen && !sight[o]) emit reappeared(o);
			sight[o] = seen;
		}
		if (layered.contains(static_cast<QQuickWindow *>(o))) {
			if (e->type() == QEvent::Enter) emit musicHover(true);
			else if (e->type() == QEvent::Leave || e->type() == QEvent::Hide) emit musicHover(false);
		}
		return QObject::eventFilter(o, e);
	}
	bool adsOn() const { return blocker->on; }
	void setAdsOn(bool v) { if (blocker->on == v) return; blocker->on = v; emit adsOnChanged(); }
	int blockedTotal() const { return total; }
	int pid() const { return int(QCoreApplication::applicationPid()); }
	QString keyringError() const { return keyErr; }
	Q_INVOKABLE void copy(const QString &text) { QGuiApplication::clipboard()->setText(text); }

	// ---- saved logins (Secret Service). Every call runs in the background and answers with a
	// signal carrying the caller's `id`: the keyring may be locked and wait for you to unlock it,
	// and Flare must not freeze meanwhile. Listing gives sites and user names only; a password is
	// fetched from the keyring when it's filled in, shown or copied.
	// One at a time, in the order asked: a delete right after a save, say, never overtakes it.
	void inTurn(const std::function<void()> &f) { turns << f; if (turns.size() == 1) f(); }
	void turnDone() { turns.removeFirst(); if (!turns.isEmpty()) { const auto f = turns.first(); f(); } }
	QList<std::function<void()>> turns;
	Q_INVOKABLE void listLogins() {
		inTurn([=] {
		secret_password_search(loginSchema(), SECRET_SEARCH_ALL, nullptr, [](GObject *, GAsyncResult *res, gpointer self) {
			Native *n = static_cast<Native *>(self);
			GError *err = nullptr;
			GList *items = secret_password_search_finish(res, &err);
			n->turnDone();
			QVariantList out;
			if (n->noteError(err)) for (GList *l = items; l; l = l->next) {
				GHashTable *a = secret_retrievable_get_attributes(SECRET_RETRIEVABLE(l->data));
				out << QVariantMap { { "host", QString::fromUtf8((const char *)g_hash_table_lookup(a, "host")) },
					{ "user", QString::fromUtf8((const char *)g_hash_table_lookup(a, "user")) },
					{ "made", qint64(secret_retrievable_get_created(SECRET_RETRIEVABLE(l->data))) } };
				g_hash_table_unref(a);
			}
			g_list_free_full(items, g_object_unref);
			emit n->loginsListed(out);
		}, this, "app", "flare", nullptr);
		});
	}
	Q_INVOKABLE void saveLogin(const QString &host, const QString &user, const QString &password, int id) {
		const QByteArray h = host.toUtf8(), u = user.toUtf8(), p = password.toUtf8();
		const QByteArray label = ("Flare: " + host + (user.isEmpty() ? QString() : " (" + user + ")")).toUtf8();
		inTurn([=] {
		secret_password_store(loginSchema(), SECRET_COLLECTION_DEFAULT, label.constData(), p.constData(), nullptr,
			[](GObject *, GAsyncResult *res, gpointer data) {
				auto *c = static_cast<Call *>(data);
				GError *err = nullptr;
				secret_password_store_finish(res, &err);
				c->n->turnDone();
				const bool ok = c->n->noteError(err);
				emit c->n->done(c->id, ok, QString());
				if (ok) emit c->n->loginsChanged();
				delete c;
			}, new Call { this, id }, "app", "flare", "host", h.constData(), "user", u.constData(), nullptr);
		});
	}
	Q_INVOKABLE void password(const QString &host, const QString &user, int id) {
		const QByteArray h = host.toUtf8(), u = user.toUtf8();
		inTurn([=] {
		secret_password_lookup(loginSchema(), nullptr, [](GObject *, GAsyncResult *res, gpointer data) {
			auto *c = static_cast<Call *>(data);
			GError *err = nullptr;
			gchar *p = secret_password_lookup_finish(res, &err);
			c->n->turnDone();
			const bool ok = c->n->noteError(err);
			emit c->n->done(c->id, ok && p, p ? QString::fromUtf8(p) : QString());
			if (p) secret_password_free(p);
			delete c;
		}, new Call { this, id }, "app", "flare", "host", h.constData(), "user", u.constData(), nullptr);
		});
	}
	Q_INVOKABLE void removeLogin(const QString &host, const QString &user) {
		const QByteArray h = host.toUtf8(), u = user.toUtf8();
		inTurn([=] {
		secret_password_clear(loginSchema(), nullptr, [](GObject *, GAsyncResult *res, gpointer self) {
			Native *n = static_cast<Native *>(self);
			GError *err = nullptr;
			secret_password_clear_finish(res, &err);
			n->turnDone();
			n->noteError(err);
			emit n->loginsChanged();
		}, this, "app", "flare", "host", h.constData(), "user", u.constData(), nullptr);
		});
	}

	// Strong passwords to pick from, for a site that wants a new one: the page takes the first that keeps
	// its rules (Flare.qml suggest). No lookalike letters. From the system's own randomness.
	Q_INVOKABLE QStringList newPasswords() const {
		static const QString letters = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789";
		auto some = [](int n) {
			static const QRegularExpression lower("[a-z]"), upper("[A-Z]"), digit("[0-9]");
			QString s;
			do {
				s.clear();
				for (int i = 0; i < n; ++i) s += letters[QRandomGenerator::system()->bounded(int(letters.size()))];
			} while (!s.contains(lower) || !s.contains(upper) || !s.contains(digit));
			return s;
		};
		auto groups = [&](int n, const QString &between) {
			const QString s = some(n * 6);
			QStringList g;
			for (int i = 0; i < n; ++i) g << s.mid(i * 6, 6);
			return g.join(between);
		};
		return { groups(3, "-"), groups(3, "!"), some(18), some(15) + "!", some(16), some(11) + "!", some(12), some(10), groups(5, "-") };
	}
	// One login into awl's vault, locked or not (scripts/keeper.py drop); done answers with what it says.
	// It goes over a pipe, never on the command line, which other programs can read.
	Q_INVOKABLE void toVault(const QString &script, const QVariantMap &login, int id) {
		auto *p = new QProcess(this);
		connect(p, &QProcess::finished, this, [this, p, id](int code) {
			emit done(id, code == 0, QString::fromUtf8(p->readAllStandardOutput()).trimmed());
			p->deleteLater();
		});
		connect(p, &QProcess::errorOccurred, this, [this, p, id](QProcess::ProcessError e) {
			if (e == QProcess::FailedToStart) { emit done(id, false, QString()); p->deleteLater(); }
		});
		p->start("python3", { script, "drop" });
		p->write(QJsonDocument(QJsonObject::fromVariantMap(login)).toJson(QJsonDocument::Compact));
		p->closeWriteChannel();
	}

	Q_INVOKABLE QString read(const QString &path) const {
		QFile f(path);
		return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString();
	}
	Q_INVOKABLE bool write(const QString &path, const QString &text) {
		QDir().mkpath(QFileInfo(path).absolutePath());
		QSaveFile f(path);
		if (!f.open(QIODevice::WriteOnly)) return false;
		f.write(text.toUtf8());
		return f.commit();
	}
	Q_INVOKABLE QString env(const QString &name) const { return qEnvironmentVariable(name.toLocal8Bit().constData()); }
	Q_INVOKABLE bool exists(const QString &path) const { return QFileInfo::exists(path); }
	Q_INVOKABLE void watch(const QString &path) { if (QFile::exists(path)) watcher.addPath(path); }
	Q_INVOKABLE void run(const QStringList &argv) { if (!argv.isEmpty()) QProcess::startDetached(argv.first(), argv.mid(1)); }

	// ---- Web apps (WebApp.qml): each is its shortcut, with X-Awl-Web-App for the address it opens at
	// and X-Awl-Web-Scope for the part of the site that is the app.
	static QString appsDir() { return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + "/applications"; }
	static QString appIcons() { return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + "/awl/web-app-icons"; }
	static bool isWebApp(const QString &id) {
		static const QRegularExpression ok("^awl-web-[a-z0-9-]{1,60}$");
		return ok.match(id).hasMatch();
	}
	// { id, name, url, scope, icon }, or an empty one if it isn't installed
	Q_INVOKABLE QVariantMap webApp(const QString &id) const {
		if (!isWebApp(id)) return {};
		QHash<QString, QString> e;
		const QStringList lines = read(appsDir() + "/" + id + ".desktop").split('\n');
		for (const QString &l : lines) {
			const int eq = l.indexOf('=');
			if (eq > 0 && !e.contains(l.left(eq))) e[l.left(eq)] = l.mid(eq + 1).replace("\\\\", "\\");
		}
		const QUrl url(e.value("X-Awl-Web-App"));
		if (!web(url)) return {};
		return { { "id", id }, { "name", e.value("Name") }, { "url", url.toString(QUrl::FullyEncoded) },
			{ "scope", scopeOf(url, e.value("X-Awl-Web-Scope")) }, { "icon", QUrl::fromLocalFile(e.value("Icon")).toString() } };
	}
	Q_INVOKABLE QVariantList webApps() const {
		QVariantList out;
		for (const QString &f : QDir(appsDir()).entryList({ "awl-web-*.desktop" }, QDir::Files)) {
			const QVariantMap a = webApp(f.chopped(8));
			if (!a.isEmpty()) out << a;
		}
		std::sort(out.begin(), out.end(), [](const QVariant &a, const QVariant &b) {
			return QString::localeAwareCompare(a.toMap().value("name").toString(), b.toMap().value("name").toString()) < 0; });
		return out;
	}
	// What a page would be as an app. page: what it says about itself (Flare.qml pageSays): { title, name,
	// manifest, icons: [{ src, sizes }] }. Its manifest and its picture are fetched, then webAppLooked
	// answers with { name, url, scope, icon (a data: address) }.
	Q_INVOKABLE void webAppLook(const QString &at, const QVariantMap &page, int id) {
		const QUrl here(at);
		if (!web(here)) return;
		QList<QPair<int, QUrl>> icons;
		for (const QVariant &v : page.value("icons").toList()) {
			const QVariantMap i = v.toMap();
			icons << qMakePair(iconSize(i.value("sizes").toString()), here.resolved(QUrl(i.value("src").toString())));
		}
		const QString manifest = page.value("manifest").toString();
		fetch(manifest.isEmpty() ? QUrl() : here.resolved(QUrl(manifest)), [this, here, page, icons, id](const QByteArray &data, const QUrl &from) {
			const QJsonObject m = QJsonDocument::fromJson(data).object();
			QVariantMap a;
			for (const QString &n : { m.value("short_name").toString(), m.value("name").toString(), page.value("name").toString(),
					page.value("title").toString(), here.host() })
				if (a.value("name").toString().isEmpty()) a["name"] = plainName(n);
			// where it starts: its own say, if that's on this site; else this page
			QUrl start = m.contains("start_url") ? from.resolved(QUrl(m.value("start_url").toString())) : here;
			if (!web(start) || !sameSite(start, here)) start = here;
			a["url"] = start.toString(QUrl::FullyEncoded);
			a["scope"] = scopeOf(start, m.contains("scope") ? from.resolved(QUrl(m.value("scope").toString())).toString() : QString());
			// the app's own pictures first, then the page's
			QList<QPair<int, QUrl>> all;
			for (const QJsonValue v : m.value("icons").toArray()) {
				const QJsonObject i = v.toObject();
				const QString purpose = i.value("purpose").toString();
				if (!purpose.isEmpty() && !purpose.contains("any") && !purpose.contains("maskable")) continue;
				all << qMakePair(iconSize(i.value("sizes").toString()) + (purpose == "maskable" ? -1 : 0), from.resolved(QUrl(i.value("src").toString())));
			}
			all += icons;
			// the smallest that is big enough, else the biggest
			std::stable_sort(all.begin(), all.end(), [](const auto &x, const auto &y) {
				const bool bx = x.first >= 191, by = y.first >= 191;
				return bx != by ? bx : bx ? x.first < y.first : x.first > y.first;
			});
			QList<QUrl> urls;
			for (const auto &i : all) if (!urls.contains(i.second)) urls << i.second;
			urls = urls.mid(0, 5);
			const QUrl usual = here.resolved(QUrl("/favicon.ico"));
			if (!urls.contains(usual)) urls << usual;
			tryIcon(urls, a, id);
		});
	}
	// Puts it in the Start menu: { name, url, scope, icon } as looked up. Gives back its id, or "".
	Q_INVOKABLE QString installWebApp(const QVariantMap &a) {
		const QUrl url(a.value("url").toString());
		if (!web(url)) return {};
		const QString name = plainName(a.value("name").toString()).isEmpty() ? url.host() : plainName(a.value("name").toString());
		const QString address = url.toString(QUrl::FullyEncoded);
		QString slug = name.toLower().replace(QRegularExpression("[^a-z0-9]+"), "-").left(30);
		slug.remove(QRegularExpression("^-+|-+$"));
		const QString id = "awl-web-" + (slug.isEmpty() ? QString("app") : slug) + "-"
			+ QString::fromLatin1(QCryptographicHash::hash(address.toUtf8(), QCryptographicHash::Sha1).toHex().left(6));
		const QString picture = appIcons() + "/" + id + ".png";
		QDir().mkpath(appIcons());
		QSaveFile p(picture);
		if (!p.open(QIODevice::WriteOnly)) return {};
		p.write(QByteArray::fromBase64(a.value("icon").toString().section(',', 1).toLatin1()));
		if (!p.commit()) return {};
		// how awl starts its apps: through awl-run where that's installed, else this very program
		QString start = "awl-run flare/flare";
		if (QStandardPaths::findExecutable("awl-run").isEmpty()) {
			start = QCoreApplication::applicationFilePath();
			start.replace(QRegularExpression("([\"`$\\\\])"), "\\\\1").replace("\\", "\\\\").replace("%", "%%");
			start = '"' + start + '"';
		}
		const QString text = "[Desktop Entry]\nType=Application\nName=" + QString(name).replace("\\", "\\\\")
			+ "\nComment=Web app: " + url.host() + "\nExec=" + start + " --app=" + id + "\nIcon=" + picture
			+ "\nTerminal=false\nCategories=Network;\nStartupWMClass=" + id
			+ "\nX-Awl-Web-App=" + address + "\nX-Awl-Web-Scope=" + scopeOf(url, a.value("scope").toString()) + "\n";
		if (!write(appsDir() + "/" + id + ".desktop", text)) return {};
		for (const QVariant &v : webApps()) // the same one, under its old name
			if (v.toMap().value("url") == address && v.toMap().value("id") != id) removeWebApp(v.toMap().value("id").toString());
		emit webAppsChanged();
		return id;
	}
	Q_INVOKABLE void removeWebApp(const QString &id) {
		if (!isWebApp(id)) return;
		QFile::remove(appsDir() + "/" + id + ".desktop");
		QFile::remove(appIcons() + "/" + id + ".png");
		emit webAppsChanged();
	}
	// Shows a window as an app of its own: a window's app id is the program's at the moment it appears.
	Q_INVOKABLE void showAs(QObject *object, const QString &id) {
		auto *w = qobject_cast<QQuickWindow *>(object);
		if (!w) return;
		const QString own = QGuiApplication::desktopFileName();
		if (isWebApp(id)) QGuiApplication::setDesktopFileName(id);
		w->show();
		QGuiApplication::setDesktopFileName(own);
	}

	// Ad blocker
	Q_INVOKABLE void attach(QObject *profileObject) {
		profile = qobject_cast<QQuickWebEngineProfile *>(profileObject);
		if (!profile) return;
		profile->setUrlRequestInterceptor(blocker);
		if (auto *x = profile->extensionManager()) {
			connect(x, &QWebEngineExtensionManager::installFinished, this, [this](const QWebEngineExtensionInfo &e) {
				if (!e.error().isEmpty()) emit extensionError(e.error());
				else if (auto *m = profile->extensionManager()) m->setExtensionEnabled(e, true);
				emit extensionsChanged();
			});
			connect(x, &QWebEngineExtensionManager::loadFinished, this, [this](const QWebEngineExtensionInfo &e) {
				if (!e.error().isEmpty()) emit extensionError(e.error());
				emit extensionsChanged();
			});
			connect(x, &QWebEngineExtensionManager::uninstallFinished, this, [this] { emit extensionsChanged(); });
			connect(x, &QWebEngineExtensionManager::unloadFinished, this, [this] { emit extensionsChanged(); });
		}
	}
	Q_INVOKABLE int blockedOn(const QString &host) const { return counts.value(host); }
	Q_INVOKABLE void resetBlocked(const QString &host) { counts.remove(host); emit blockedChanged(host); }
	Q_INVOKABLE void setAllowed(const QStringList &hosts) {
		QMutexLocker l(&blocker->m);
		blocker->allow = QSet<QString>(hosts.begin(), hosts.end());
	}

	// Performance limits. memMB 0 = no cap; cpu is a share of the whole computer, 0 = no cap.
	Q_INVOKABLE void setLimits(int memMB, int cpuPercent) {
		if (!scoped()) return;
		const QString mem = memMB > 0 ? QString::number(memMB) + "M" : "infinity";
		const QString cpu = cpuPercent > 0 ? QString::number(cpuPercent * QThread::idealThreadCount()) + "%" : "";
		QProcess::startDetached("systemctl", { "--user", "set-property", "--runtime",
			qEnvironmentVariable("FLARE_SCOPE"), "MemoryHigh=" + mem, "CPUQuota=" + cpu });
	}
	// Memory Flare uses now, in MB (all its processes), or -1 if unknown.
	Q_INVOKABLE int memoryMB() const {
		if (!scoped()) return -1;
		QFile c("/proc/self/cgroup");
		if (!c.open(QIODevice::ReadOnly)) return -1;
		const QString line = QString::fromUtf8(c.readAll()).trimmed().section('\n', 0, 0);
		QFile m("/sys/fs/cgroup" + line.section("::", 1) + "/memory.current");
		if (!m.open(QIODevice::ReadOnly)) return -1;
		return int(m.readAll().trimmed().toLongLong() / (1024 * 1024));
	}

	// Extensions
	Q_INVOKABLE QVariantList extensions() const {
		QVariantList out;
		auto *x = profile ? profile->extensionManager() : nullptr;
		if (!x) return out;
		for (const auto &e : x->extensions()) {
			if (!e.isInstalled()) continue; // Chromium's own built-in ones
			out << QVariantMap { { "id", e.id() }, { "name", e.name() }, { "about", e.description() },
				{ "enabled", e.isEnabled() }, { "popup", e.actionPopupUrl() }, { "error", e.error() } };
		}
		return out;
	}
	Q_INVOKABLE void setExtensionEnabled(const QString &id, bool on) {
		if (auto *x = profile ? profile->extensionManager() : nullptr)
			for (const auto &e : x->extensions()) if (e.id() == id) x->setExtensionEnabled(e, on);
		emit extensionsChanged();
	}
	Q_INVOKABLE void removeExtension(const QString &id) {
		if (auto *x = profile ? profile->extensionManager() : nullptr)
			for (const auto &e : x->extensions()) if (e.id() == id) x->uninstallExtension(e);
	}
	// A folder, a .zip or a .crx file.
	Q_INVOKABLE void installExtension(const QString &path) {
		auto *x = profile ? profile->extensionManager() : nullptr;
		if (!x) { emit extensionError("Extensions aren't available in this Qt"); return; }
		QString p = path.startsWith("file://") ? QUrl(path).toLocalFile() : path;
		if (p.endsWith(".crx", Qt::CaseInsensitive)) p = crxToZip(p);
		if (p.isEmpty()) { emit extensionError("That file isn't a Chrome extension"); return; }
		x->installExtension(p);
	}
	// Fetches an extension from the Chrome Web Store by its id and installs it.
	Q_INVOKABLE void installFromStore(const QString &id) {
		const QUrl url("https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0"
			"&acceptformat=crx2,crx3&x=id%3D" + id + "%26installsource%3Dondemand%26uc");
		auto *reply = net.get(QNetworkRequest(url));
		connect(reply, &QNetworkReply::finished, this, [this, reply, id] {
			reply->deleteLater();
			const QByteArray data = reply->readAll();
			if (reply->error() != QNetworkReply::NoError || !data.startsWith("Cr24")) {
				emit extensionError("Couldn't get that extension from the Chrome Web Store");
				return;
			}
			const QString file = dataDir() + "/incoming/" + id + ".crx";
			QDir().mkpath(QFileInfo(file).absolutePath());
			QFile f(file);
			if (f.open(QIODevice::WriteOnly)) { f.write(data); f.close(); installExtension(file); }
		});
	}

signals:
	void adsOnChanged();
	void blockedChanged(const QString &host);
	void fileChanged(const QString &path);
	void extensionsChanged();
	void extensionError(const QString &message);
	void opened(const QString &url); // another `flare <url>` (or --app=ID) was started
	void musicMessage(const QString &line); // a line from awl (MusicHost.qml answers)
	void musicHover(bool on); // the cursor came onto the music surface, or left it
	void reappeared(QObject *window);
	void webAppsChanged();
	void webAppLooked(int id, const QVariantMap &app); // answers webAppLook
	void loginsChanged();
	void loginsListed(const QVariantList &logins);
	void done(int id, bool ok, const QString &value); // answers saveLogin, password and toVault
	void mediaCommand(const QString &player, const QString &what, double arg); // the desktop asks one of the players: play, pause, playpause, next, previous, seek (to, seconds), volume (0..1), raise

public:
	void open(const QString &url) { emit opened(url); }

private:
	// Remembers what went wrong with the keyring. Under Hyprland nothing starts KDE's keyring
	// service on its own, so the first failure starts it.
	struct Call { Native *n; int id; };
public:
	bool noteError(GError *err) {
		const QString was = keyErr;
		if (err) {
			keyErr = QString::fromUtf8(err->message);
			g_error_free(err);
			if (!triedKeyring) { triedKeyring = true; QProcess::startDetached("/usr/bin/ksecretd", {}); }
		} else keyErr.clear();
		if (was != keyErr) emit loginsChanged();
		return !err;
	}
private:
	// ---- web apps
	static bool web(const QUrl &u) { return u.isValid() && (u.scheme() == "https" || u.scheme() == "http") && !u.host().isEmpty(); }
	static bool sameSite(const QUrl &a, const QUrl &b) { return a.scheme() == b.scheme() && a.host() == b.host() && a.port() == b.port(); }
	static QString plainName(QString n) { return n.replace(QRegularExpression("[\\x{00}-\\x{1f}\\x{7f}]"), " ").simplified().left(60); }
	// The part of the site that is the app: what it says, if its first page is in it; else the whole site
	static QString scopeOf(const QUrl &start, const QString &said) {
		const QUrl s = QUrl(said).adjusted(QUrl::RemoveQuery | QUrl::RemoveFragment);
		if (web(s) && sameSite(s, start) && s.path().startsWith('/') && start.path().startsWith(s.path())) return s.toString(QUrl::FullyEncoded);
		return start.resolved(QUrl("/")).toString(QUrl::FullyEncoded);
	}
	// "192x192 512x512" → 512; "any" (a drawing, sharp at any size) → 512
	static int iconSize(const QString &sizes) {
		int best = 0;
		for (const QString &s : sizes.toLower().split(' ', Qt::SkipEmptyParts)) best = std::max(best, s == "any" ? 512 : s.section('x', 0, 0).toInt());
		return best;
	}
	void fetch(const QUrl &url, std::function<void(const QByteArray &, const QUrl &)> then) {
		if (!web(url) && url.scheme() != "data") { then({}, url); return; }
		QNetworkRequest r(url);
		r.setTransferTimeout(8000);
		if (profile) r.setHeader(QNetworkRequest::UserAgentHeader, profile->httpUserAgent());
		auto *reply = net.get(r);
		connect(reply, &QNetworkReply::downloadProgress, reply, [reply](qint64 got, qint64) { if (got > (8 << 20)) reply->abort(); });
		connect(reply, &QNetworkReply::finished, this, [reply, then] {
			reply->deleteLater();
			then(reply->error() == QNetworkReply::NoError ? reply->readAll() : QByteArray(), reply->url());
		});
	}
	void tryIcon(QList<QUrl> urls, QVariantMap a, int id) {
		if (urls.isEmpty()) { looked(a, QImage(), id); return; }
		const QUrl next = urls.takeFirst();
		fetch(next, [this, urls, a, id](const QByteArray &data, const QUrl &) {
			const QImage i = picture(data);
			if (i.isNull()) tryIcon(urls, a, id); else looked(a, i, id);
		});
	}
	// Only the kinds sites use: Qt here can read many more, which nothing from the web should reach.
	static QImage picture(QByteArray data) {
		QBuffer b(&data);
		b.open(QIODevice::ReadOnly);
		QImageReader r(&b);
		static const QList<QByteArray> kinds { "png", "jpeg", "webp", "ico", "svg", "gif", "bmp" };
		if (data.isEmpty() || !kinds.contains(r.format())) return {};
		const QSize size = r.size();
		if (size.width() > 4096 || size.height() > 4096) return {};
		if (r.format() == "svg") {
			if (!size.isEmpty()) r.setScaledSize(size.scaled(256, 256, Qt::KeepAspectRatio));
			return r.read();
		}
		QImage best = r.read(); // an .ico has several sizes
		for (int n = 0; n < 16 && r.format() == "ico" && r.jumpToNextImage(); ++n) {
			const QImage i = r.read();
			if (i.width() > best.width()) best = i;
		}
		return best;
	}
	// The picture as an app's: 256 across. A tiny one (a tab's icon) goes on a tile, and with none at
	// all the tile has the name's first letter.
	void looked(QVariantMap a, const QImage &from, int id) {
		QImage out(256, 256, QImage::Format_ARGB32_Premultiplied);
		out.fill(Qt::transparent);
		QPainter p(&out);
		p.setRenderHints(QPainter::Antialiasing | QPainter::SmoothPixmapTransform | QPainter::TextAntialiasing);
		const bool small = std::max(from.width(), from.height()) < 96;
		if (small) {
			QPainterPath tile;
			tile.addRoundedRect(QRectF(8, 8, 240, 240), 56, 56);
			p.fillPath(tile, QColor("#2c2938"));
		}
		if (!from.isNull()) {
			const int most = small ? 128 : 256;
			const QImage i = from.scaled(most, most, Qt::KeepAspectRatio, Qt::SmoothTransformation);
			p.drawImage((256 - i.width()) / 2, (256 - i.height()) / 2, i);
		} else {
			QFont f = QGuiApplication::font();
			f.setPixelSize(140);
			f.setBold(true);
			p.setFont(f);
			p.setPen(QColor("#ff8a3d"));
			p.drawText(QRect(0, 0, 256, 256), Qt::AlignCenter, a.value("name").toString().left(1).toUpper());
		}
		p.end();
		QByteArray png;
		QBuffer b(&png);
		b.open(QIODevice::WriteOnly);
		out.save(&b, "PNG");
		a["icon"] = "data:image/png;base64," + QString::fromLatin1(png.toBase64());
		emit webAppLooked(id, a);
	}
	QString keyErr;
	bool triedKeyring = false;
	// A .crx is a zip with a signed header in front: drop the header.
	QString crxToZip(const QString &path) {
		QFile f(path);
		if (!f.open(QIODevice::ReadOnly)) return {};
		const QByteArray d = f.readAll();
		if (!d.startsWith("Cr24") || d.size() < 16) return {};
		auto u32 = [&](int at) { return quint32(uchar(d[at])) | quint32(uchar(d[at + 1])) << 8 | quint32(uchar(d[at + 2])) << 16 | quint32(uchar(d[at + 3])) << 24; };
		const quint32 version = u32(4);
		qsizetype start = 0;
		if (version == 3) start = 12 + u32(8);
		else if (version == 2) start = 16 + u32(8) + u32(12);
		else return {};
		const QString out = QFileInfo(path).absolutePath() + "/" + QFileInfo(path).completeBaseName() + ".zip";
		QFile z(out);
		if (!z.open(QIODevice::WriteOnly)) return {};
		z.write(d.mid(start));
		return out;
	}
	Blocker *blocker = nullptr;
	QQuickWebEngineProfile *profile = nullptr;
	QHash<QString, int> counts;
	int total = 0;
	QFileSystemWatcher watcher;
	QNetworkAccessManager net;
};

// Widevine plays Spotify's protected music. It isn't Flare's to ship: Firefox (or Zen) fetches it into
// its profile once "Play DRM-controlled content" is on. The web engine looks only in ~/.mozilla, and
// Firefox now keeps its profiles in ~/.config/mozilla: the newest copy in any of these, or "".
static QString browserWidevine() {
	const QString home = QDir::homePath();
	const QString config = qEnvironmentVariable("XDG_CONFIG_HOME", home + "/.config");
	const QStringList roots {
		config + "/mozilla/firefox", home + "/.mozilla/firefox",
		home + "/.zen", config + "/zen",
		home + "/.var/app/org.mozilla.firefox/config/mozilla/firefox", home + "/.var/app/org.mozilla.firefox/.mozilla/firefox",
		home + "/.var/app/app.zen_browser.zen/.zen", home + "/.var/app/app.zen_browser.zen/config/zen",
	};
	QString best;
	QVersionNumber newest;
	for (const QString &root : roots)
		for (const QFileInfo &profile : QDir(root).entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot))
			for (const QFileInfo &v : QDir(profile.absoluteFilePath() + "/gmp-widevinecdm").entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot)) {
				const QString so = v.absoluteFilePath() + "/libwidevinecdm.so";
				const QVersionNumber n = QVersionNumber::fromString(v.fileName());
				if (QFileInfo(so).isFile() && !so.contains(' ') && (best.isEmpty() || n > newest)) { best = so; newest = n; }
			}
	return best;
}

int main(int argc, char *argv[]) {
	// Run inside a systemd scope of our own, so the performance limits can be set while running.
	if (qEnvironmentVariableIsEmpty("FLARE_SCOPE") && qEnvironmentVariableIsEmpty("FLARE_NO_SCOPE")
		&& access("/usr/bin/systemd-run", X_OK) == 0
		&& access((qEnvironmentVariable("XDG_RUNTIME_DIR") + "/bus").toLocal8Bit().constData(), F_OK) == 0) {
		const QByteArray unit = "flare-" + QByteArray::number(getpid()) + ".scope";
		qputenv("FLARE_SCOPE", unit);
		QList<QByteArray> args { "systemd-run", "--user", "--scope", "--quiet", "--collect", "--unit=" + unit, "--" };
		for (int i = 0; i < argc; ++i) args << QByteArray(argv[i]);
		QList<char *> raw;
		for (auto &a : args) raw << a.data();
		raw << nullptr;
		execv("/usr/bin/systemd-run", raw.data());
		qunsetenv("FLARE_SCOPE"); // couldn't: run without limits
	}

	// The web engine has a media entry of its own on the bus; Flare's (Mpris above) replaces it, so a
	// song isn't listed twice. Its entry has no picture and can't bring the tab forward.
	// And where Widevine is (browserWidevine above), read only now: a copy that turns up later
	// needs Flare started again (awl's Spotify tab offers that).
	{
		QByteArray flags = qgetenv("QTWEBENGINE_CHROMIUM_FLAGS");
		const int at = flags.indexOf("--disable-features=");
		if (at >= 0) flags.insert(at + int(strlen("--disable-features=")), "HardwareMediaKeyHandling,");
		else flags += (flags.isEmpty() ? "" : " ") + QByteArray("--disable-features=HardwareMediaKeyHandling");
		if (!flags.contains("--widevine-path")) {
			const QString widevine = browserWidevine();
			if (!widevine.isEmpty()) flags += " --widevine-path=" + widevine.toLocal8Bit();
		}
		qputenv("QTWEBENGINE_CHROMIUM_FLAGS", flags);
	}
	QtWebEngineQuick::initialize(); // must come before the application
	QGuiApplication app(argc, argv);
	app.setApplicationName("flare");
	app.setOrganizationName("awl");
	app.setDesktopFileName("awl-flare"); // the window's app id
	app.setQuitOnLastWindowClosed(false); // the browser window decides (it may stay hidden for awl's music)
	QStringList args = app.arguments().mid(1);
	const bool musicOnly = args.removeAll("--music") > 0;
	const QString first = args.isEmpty() ? QString() : args.first();

	// One Flare at a time: hand the address to the one that's open.
	const QString rt = qEnvironmentVariable("XDG_RUNTIME_DIR");
	const QString sock = rt.isEmpty() ? "flare-" + QString::number(getuid()) : rt + "/flare.sock";
	{
		QLocalSocket s;
		s.connectToServer(sock);
		if (s.waitForConnected(300)) {
			if (musicOnly) return 0; // it's there, and serves awl's music already
			s.write((first.isEmpty() ? QString("\n") : first + "\n").toUtf8());
			s.waitForBytesWritten(500);
			return 0;
		}
	}
	QLocalServer::removeServer(sock);
	QLocalServer server;
	server.listen(sock);

	Native native;
	native.bg = musicOnly || first.startsWith("--app="); // a web app opens without the browser's window
	// awl's music: a line of JSON each way
	const QString musicSock = rt.isEmpty() ? "flare-music-" + QString::number(getuid()) : rt + "/flare-music.sock";
	QLocalServer::removeServer(musicSock);
	QLocalServer music;
	music.setSocketOptions(QLocalServer::UserAccessOption);
	music.listen(musicSock);
	QObject::connect(&music, &QLocalServer::newConnection, &native, [&] {
		while (auto *c = music.nextPendingConnection()) {
			native.musicClients << c;
			QObject::connect(c, &QLocalSocket::readyRead, &native, [c, &native] {
				while (c->canReadLine()) {
					const QString line = QString::fromUtf8(c->readLine()).trimmed();
					if (!line.isEmpty()) emit native.musicMessage(line);
				}
			});
			QObject::connect(c, &QLocalSocket::disconnected, &native, [c, &native] {
				native.musicClients.removeAll(c);
				c->deleteLater();
				emit native.musicMessage("{\"gone\":true}"); // awl went away: don't leave its site lying over the screen
			});
		}
	});
	QObject::connect(&server, &QLocalServer::newConnection, &native, [&] {
		while (auto *c = server.nextPendingConnection()) {
			QObject::connect(c, &QLocalSocket::readyRead, &native, [c, &native] {
				native.open(QString::fromUtf8(c->readAll()).trimmed());
				c->deleteLater();
			});
		}
	});
	qmlRegisterSingletonInstance("Flare.Native", 1, 0, "Native", &native);

	QQmlApplicationEngine engine;
	engine.rootContext()->setContextProperty("startUrl", first);
	const QString here = QFileInfo(QString::fromLocal8Bit(qgetenv("FLARE_QML"))).exists()
		? QString::fromLocal8Bit(qgetenv("FLARE_QML"))
		: QDir(QCoreApplication::applicationDirPath()).filePath("Flare.qml");
	engine.load(QUrl::fromLocalFile(here));
	if (engine.rootObjects().isEmpty()) return 1;
	return app.exec();
}

#include "main.moc"
