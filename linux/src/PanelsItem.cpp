#include "PanelsItem.h"
#include "StatsCache.h"
#include <QQuickWindow>
#include <QSGImageNode>
#include <QSGRectangleNode>

PanelsItem::PanelsItem(QQuickItem *parent) : QQuickItem(parent) { setFlag(ItemHasContents); }

void PanelsItem::setState(const ScreenState &state) {
    scale = state.scale;
    if (content.update(state, [&](Species s) -> StatsCache & { return state.engine->statistics(s); })) update();
}

namespace {
/// What one piece of the screen is drawn with. Its child is made again when its picture changes.
struct PieceNode : QSGNode {
    qint64 key = 0;
};
}

QSGNode *PanelsItem::updatePaintNode(QSGNode *old, UpdatePaintNodeData *) {
    const auto &pieces = content.pieces();
    QSGNode *root = old;
    if (!root) {
        root = new QSGNode;
        std::array<QSGNode *, Piece::GroupCount> groups;
        for (auto &group : groups) root->appendChildNode(group = new QSGOpacityNode);
        for (const Piece &p : pieces) groups[p.group]->appendChildNode(new PieceNode);
    }
    std::array<QSGNode *, Piece::GroupCount> next;
    for (int i = 0; i < Piece::GroupCount; ++i) {
        auto *group = static_cast<QSGOpacityNode *>(root->childAtIndex(i));
        group->setOpacity(content.opacity(Piece::Group(i)));
        next[i] = group->firstChild();
    }
    for (const Piece &p : pieces) {
        auto *holder = static_cast<PieceNode *>(next[p.group]);
        next[p.group] = holder->nextSibling();
        const bool isBox = p.kind == Piece::Box;
        const QRectF rect(p.rect.topLeft() / scale, p.rect.size() / scale);
        const bool shown = !p.hidden && !rect.isEmpty() && (isBox || !p.image.isNull());
        const qint64 key = isBox ? 0 : p.image.cacheKey();
        if (QSGNode *child = holder->firstChild(); child && (!shown || holder->key != key)) {
            holder->removeChildNode(child);
            delete child;
        }
        if (!shown) continue;
        holder->key = key;
        if (isBox) {
            auto *node = static_cast<QSGRectangleNode *>(holder->firstChild());
            if (!node) holder->appendChildNode(node = window()->createRectangleNode());
            node->setRect(rect);
            node->setColor(p.color);
        } else {
            auto *node = static_cast<QSGImageNode *>(holder->firstChild());
            if (!node) {
                node = window()->createImageNode();
                node->setTexture(window()->createTextureFromImage(p.image, QQuickWindow::TextureHasAlphaChannel));
                node->setOwnsTexture(true);
                node->setFiltering(QSGTexture::Linear);
                node->setRect(rect);
                holder->appendChildNode(node);
            }
            node->setRect(rect);
            node->setSourceRect(p.source.isNull() ? QRectF(p.image.rect()) : p.source);
        }
    }
    return root;
}
