#include "Power.h"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>

static const QString properties = "org.freedesktop.DBus.Properties", battery = "org.freedesktop.UPower", profiles = "net.hadess.PowerProfiles",
                     portal = "org.freedesktop.portal.Desktop", portalPath = "/org/freedesktop/portal/desktop", portalSettings = "org.freedesktop.portal.Settings",
                     appearance = "org.freedesktop.appearance", motion = "reduced-motion";

Power::Power(QObject *parent) : QObject(parent) {
    auto system = QDBusConnection::systemBus(), session = QDBusConnection::sessionBus();
    for (const auto &[name, path, key] : {std::tuple{battery, "/org/freedesktop/UPower", "OnBattery"}, {profiles, "/net/hadess/PowerProfiles", "ActiveProfile"}}) {
        system.connect(name, path, properties, "PropertiesChanged", this, SLOT(systemChanged(QString, QVariantMap, QStringList)));
        askSystem(name, path, name, key);
    }
    system.connect("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep", this, SLOT(sleeping(bool)));
    session.connect(portal, portalPath, portalSettings, "SettingChanged", this, SLOT(settingChanged(QString, QString, QDBusVariant)));
    auto question = QDBusMessage::createMethodCall(portal, portalPath, portalSettings, "ReadOne");
    question << appearance << motion;
    auto *reply = new QDBusPendingCallWatcher(session.asyncCall(question), this);
    connect(reply, &QDBusPendingCallWatcher::finished, this, [this, reply] {
        QDBusPendingReply<QDBusVariant> answer = *reply;
        if (answer.isValid()) take(motion, answer.value().variant());
        reply->deleteLater();
    });
}

void Power::askSystem(const QString &service, const QString &path, const QString &interface, const QString &key) {
    auto question = QDBusMessage::createMethodCall(service, path, properties, "Get");
    question << interface << key;
    auto *reply = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(question), this);
    connect(reply, &QDBusPendingCallWatcher::finished, this, [this, reply, key] {
        QDBusPendingReply<QDBusVariant> answer = *reply;
        if (answer.isValid()) take(key, answer.value().variant());
        reply->deleteLater();
    });
}

void Power::systemChanged(const QString &, const QVariantMap &values, const QStringList &) {
    for (const auto &[key, value] : values.asKeyValueRange()) take(key, value);
}

void Power::settingChanged(const QString &group, const QString &key, const QDBusVariant &value) {
    if (group == appearance) take(key, value.variant());
}

void Power::take(const QString &key, const QVariant &value) {
    const auto before = std::tuple(onBattery, savesPower, reducedMotion);
    if (key == "OnBattery") onBattery = value.toBool();
    else if (key == "ActiveProfile") savesPower = value.toString() == "power-saver";
    else if (key == motion) reducedMotion = value.toUInt() == 1;
    if (before != std::tuple(onBattery, savesPower, reducedMotion)) emit changed();
}
