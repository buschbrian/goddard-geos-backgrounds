#pragma once
// What the rest of the system says over D-Bus: battery, power saving and reduced motion. Anything that is not there keeps its usual value.
#include <QDBusVariant>
#include <QObject>

class Power : public QObject {
    Q_OBJECT
public:
    explicit Power(QObject *parent = nullptr);
    bool onBattery = false, savesPower = false, reducedMotion = false;
signals:
    void changed();

private slots:
    void systemChanged(const QString &interface, const QVariantMap &values, const QStringList &);
    void settingChanged(const QString &group, const QString &key, const QDBusVariant &value);

private:
    void take(const QString &key, const QVariant &value);
    void askSystem(const QString &service, const QString &path, const QString &interface, const QString &key);
};
