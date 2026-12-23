#include <vector>

#include <filament/Engine.h>
#include <filament/Frustum.h>
#include <filament/RenderableManager.h>
#include <filament/Texture.h>
#include <filament/TransformManager.h>
#include <filament/Viewport.h>
#include <geometry/SurfaceOrientation.h>

#include "Log.hpp"
#include "scene/GeometrySceneAsset.hpp"

namespace thermion
{

    using namespace filament;

    GeometrySceneAsset::GeometrySceneAsset(
        Engine *engine,
        VertexBuffer *vertexBuffer,
        IndexBuffer *indexBuffer,
        MaterialInstance **materialInstances,
        size_t materialInstanceCount,
        RenderableManager::PrimitiveType primitiveType,
        Box boundingBox,
        TVertexBufferStorageMode vertexBufferStorageMode,
        GeometrySceneAsset *instanceOwner)
        : _engine(engine), 
        _vertexBuffer(vertexBuffer),
        _indexBuffer(indexBuffer),
        _instanceOwner(instanceOwner),
        _primitiveType(primitiveType),
        _vertexBufferStorageMode(vertexBufferStorageMode)
    {
        _materialInstances.insert(_materialInstances.begin(), materialInstances, materialInstances + materialInstanceCount);

        _entity = utils::EntityManager::get().create();

        auto& tm = engine->getTransformManager();
        tm.create(_entity);

        RenderableManager::Builder builder(1);
        builder.boundingBox(boundingBox)
            .geometry(0, _primitiveType, _vertexBuffer, _indexBuffer)
            .culling(!boundingBox.isEmpty())
            .receiveShadows(false)
            .castShadows(false);

        _boundingBox.min = boundingBox.getMin();
        _boundingBox.max = boundingBox.getMax();
        
        for (int i = 0; i < materialInstanceCount; i++)
        {
            builder.material(i, materialInstances[i]);
        }
        builder.build(*_engine, _entity);
    }

    GeometrySceneAsset::~GeometrySceneAsset()
    {
        auto &rm = _engine->getRenderableManager();
        auto ri = rm.getInstance(_entity);
        if (ri.isValid()) {
            rm.destroy(_entity);
        }

        auto& tm = _engine->getTransformManager();
        if (tm.getInstance(_entity).isValid()) {
            tm.destroy(_entity);
        }

        utils::EntityManager::get().destroy(_entity);

        if (_vertexBuffer && !isInstance()) {
            _engine->destroy(_vertexBuffer);
        }
        if (_indexBuffer && !isInstance())
            _engine->destroy(_indexBuffer);
        
    }

    SceneAsset *GeometrySceneAsset::createInstance(MaterialInstance **materialInstances, size_t materialInstanceCount)
    {
        if (isInstance())
        {
            Log("Cannot create an instance from another instance. Ensure you are calling createInstance with the original asset.");
            return nullptr;
        }

        if(materialInstanceCount == 0 && _materialInstances.size() > 0) {
            materialInstanceCount = _materialInstances.size();
            materialInstances = _materialInstances.data();
            TRACE("No material instances provided, re-using %d existing material instances", materialInstanceCount);
        }

        auto &rm = _engine->getRenderableManager();
        auto ri = rm.getInstance(_entity);
        filament::Box boundingBox = ri.isValid()
            ? rm.getAxisAlignedBoundingBox(ri)
            : filament::Box().set(_boundingBox.min, _boundingBox.max);

        // Copy the owner's live culling/shadow flags rather than re-deriving
        // them from the bounding box, so explicit setCulling /
        // setCastShadows / setReceiveShadows calls on the owner are inherited
        // by instances created afterwards.
        bool culling = ri.isValid() ? rm.isCullingEnabled(ri) : !boundingBox.isEmpty();
        bool castShadows = ri.isValid() ? rm.isShadowCaster(ri) : false;
        bool receiveShadows = ri.isValid() ? rm.isShadowReceiver(ri) : false;

        std::unique_ptr<GeometrySceneAsset> instance = std::make_unique<GeometrySceneAsset>(
            _engine,
            _vertexBuffer,
            _indexBuffer,
            materialInstances,
            materialInstanceCount,
            _primitiveType,
            boundingBox,
            _vertexBufferStorageMode,
            this);
        auto *raw = instance.get();
        auto instanceRi = rm.getInstance(raw->_entity);
        if (instanceRi.isValid()) {
            rm.setCulling(instanceRi, culling);
            rm.setCastShadows(instanceRi, castShadows);
            rm.setReceiveShadows(instanceRi, receiveShadows);
        }
        _instances.push_back(std::move(instance));
        return raw;
    }

    void GeometrySceneAsset::destroyInstance(SceneAsset *asset)
    {
        auto it = std::remove_if(_instances.begin(), _instances.end(), [=](auto &sceneAsset)
                                 { return sceneAsset.get() == asset; });
        _instances.erase(it, _instances.end());
    }

} // namespace thermion
